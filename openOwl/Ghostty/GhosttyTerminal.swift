import AppKit
import QuartzCore

/// Decides whether the terminal may (re)claim first responder.
///
/// SwiftUI reparents the terminal wrapper when overlay chrome is inserted or
/// removed (the ⌘P quick-open panel, the terminal search bar). Restoring focus
/// on that reattach is correct in general but must never yank the responder out
/// of a text field the user is typing into — that made ⌘P look like it "did not
/// focus" while the keystrokes landed in the shell.
///
/// Kept separate from the view so the responder-chain decision is testable
/// without a live terminal, mirroring `TerminalFallbackResponderPolicy`.
enum TerminalFocusPolicy {
    static func shouldClaimFocus(in window: NSWindow?) -> Bool {
        guard let window else { return false }
        var responder: NSResponder? = window.firstResponder
        while let current = responder {
            // NSTextView covers the shared field editor used while editing an
            // NSTextField, which is what is actually installed as first
            // responder during text entry.
            if current is NSTextView || current is NSTextField {
                return false
            }
            responder = current.nextResponder
        }
        return true
    }

    /// The pane a mouse-down should focus before AppKit handles it. A click on
    /// a window that isn't key only activates the window: `acceptsFirstMouse`
    /// is false, so `mouseDown` never runs and the clicked pane never becomes
    /// first responder — typing and ⌘F then go to the pane focused before
    /// (with splits, usually the first one). Ghostty's own app handles this
    /// with the same mouse-down monitor. Not accepting first mouse keeps that
    /// activating click out of the pty.
    static func paneToFocus<Pane: NSView>(
        _ paneType: Pane.Type,
        forClickAt locationInWindow: NSPoint,
        in window: NSWindow
    ) -> Pane? {
        guard !window.isKeyWindow,
              let contentView = window.contentView,
              let pane = contentView.hitTest(contentView.convert(locationInWindow, from: nil)) as? Pane,
              window.firstResponder !== pane else { return nil }
        return pane
    }
}

/// Core terminal NSView backed by CAMetalLayer + ghostty_surface_t.
/// Keyboard, mouse, resize, focus — mirrors Ghostty SurfaceView_AppKit.swift.
///
/// Known workaround:
/// - Composing keyAction skipped: key encoder leaks first character during composition.
class TerminalNSView: NSView, NSMenuItemValidation {
    private(set) var surface: ghostty_surface_t?
    private var surfaceCreationFailed = false
    private var failureNotice: NSView?
    private let ghosttyApp: ghostty_app_t
    private let paneID: UUID
    private var metalLayer: CAMetalLayer!
    private var trackingArea: NSTrackingArea?
    private var markedText = NSMutableAttributedString()
    private var keyTextAccumulator: [String]?
    private var lastSyncedBackingSize: CGSize?
    private var lastSyncedScale: CGFloat = 0
    private var resizeDebounceWork: DispatchWorkItem?
    /// Temporarily suppress automatic setFrameSize-driven PTY resize while the
    /// host clips the view during Right Dock animation.
    var suppressFrameSizeSync = false
    /// Whether the host (TerminalScrollView) considers this surface visible.
    /// Used by viewDidMoveToWindow to avoid briefly un-hiding a paused surface.
    private var hostVisible = true
    /// Window occlusion observer, so libghostty learns when the whole window is
    /// covered or miniaturized (AppKit has no per-view occlusion callback).
    private var occlusionObserver: NSObjectProtocol?

    weak var appManager: GhosttyAppManager?
    var onFocus: (() -> Void)?
    /// Startup options are assigned before the view enters a window and are
    /// consumed when its libghostty surface is created.
    var surfaceConfiguration = TerminalSurfaceConfiguration()
    /// Whether Metal is currently rendering (layer not hidden).
    var isRenderingActive: Bool { !(metalLayer?.isHidden ?? true) }
    var acceptsTerminalKeyboardInput: Bool {
        guard surface != nil else { return false }
        return window?.firstResponder === self && isEffectivelyVisible
    }

    init(ghosttyApp: ghostty_app_t, paneID: UUID) {
        self.ghosttyApp = ghosttyApp
        self.paneID = paneID
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Layer Setup

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = MTLCreateSystemDefaultDevice()
        layer.isOpaque = true
        layer.contentsScale = window?.backingScaleFactor ?? 2.0
        layer.isHidden = !hostVisible
        metalLayer = layer
        return layer
    }

    override var wantsUpdateLayer: Bool { true }

    // MARK: - Surface Lifecycle

    /// Toggle Metal rendering based on surface visibility.
    /// Called by TerminalScrollView when SwiftUI signals visibility changes.
    /// When hidden, metalLayer.isHidden prevents WindowServer from compositing
    /// this surface, which is the primary fix for WindowServer CPU exhaustion
    /// with many terminal surfaces.
    func setSurfaceVisibility(_ visible: Bool) {
        guard hostVisible != visible else { return }
        hostVisible = visible
        metalLayer?.isHidden = !visible
        syncSurfaceOcclusion()
    }

    /// Report visibility to libghostty.
    ///
    /// Hiding the Metal layer only stops WindowServer from compositing; the
    /// renderer thread still owns this surface's GPU resources. `set_occlusion`
    /// lets Ghostty 1.4 park a hidden surface: it drops the Metal buffers and
    /// skips work until the surface is visible again (reported upstream as
    /// ~385MiB → ~18MiB with 20 background tabs). It also drives the terminal's
    /// mode 2033 visibility reports, so TUIs can stop redrawing while hidden.
    ///
    /// The host owns pane visibility (background tabs/projects stay mounted in
    /// the ZStack), AppKit owns window occlusion, so both must agree.
    private func syncSurfaceOcclusion() {
        guard let surface else { return }
        let windowVisible = window?.occlusionState.contains(.visible) ?? false
        ghostty_surface_set_occlusion(surface, hostVisible && windowVisible)
    }

    // MARK: - Remote Size Ownership (REQ-010)

    /// Set while a remote client owns the pty size. The local view keeps its
    /// bounds; `syncSurfaceSize` stops fighting so the pty stays at the remote
    /// viewport until ownership is released.
    private var remoteSizeOwner: (cols: Int, rows: Int)?

    /// Give size control to a remote client and resize the pty to its viewport.
    @discardableResult
    func beginRemoteSizeOwnership(cols: Int, rows: Int) -> Bool {
        guard let surface, cols > 0, rows > 0 else { return false }
        remoteSizeOwner = (cols, rows)
        resizeDebounceWork?.cancel()
        resizeDebounceWork = nil
        applySurfaceSize(cols: cols, rows: rows)
        AppLogger.log("remote", "pane=%@ size owner=remote %dx%d", paneID.uuidString.prefix(8) as CVarArg, cols, rows)
        return true
    }

    /// Hand size control back to the local viewport.
    func endRemoteSizeOwnership() {
        guard remoteSizeOwner != nil else { return }
        remoteSizeOwner = nil
        resetRemoteScale()
        AppLogger.log("remote", "pane=%@ size owner=desktop", paneID.uuidString.prefix(8) as CVarArg)
        syncSurfaceSize(reason: "remote-detached", force: true)
    }

    /// Resize the pty to an exact cell grid using the current cell metrics.
    private func applySurfaceSize(cols: Int, rows: Int) {
        guard let surface else { return }
        let size = ghostty_surface_size(surface)
        let cellWidth = size.cell_width_px > 0
            ? size.cell_width_px
            : UInt32(max(1, Int(size.width_px) / max(Int(size.columns), 1)))
        let cellHeight = size.cell_height_px > 0
            ? size.cell_height_px
            : UInt32(max(1, Int(size.height_px) / max(Int(size.rows), 1)))
        let width = UInt32(cols) * cellWidth
        let height = UInt32(rows) * cellHeight
        lastSyncedBackingSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        ghostty_surface_set_size(surface, width, height)
        applyRemoteScale(width: CGFloat(width), height: CGFloat(height))
        needsDisplay = true
    }

    /// The person at the desk is working in this pane again (focus, click,
    /// typing): reclaim the pty size from a remote client that still owns it.
    private func takeBackRemoteSizeIfOwned() {
        guard remoteSizeOwner != nil else { return }
        appManager?.takeBackRemoteSize(paneID: paneID)
    }

    /// Scale the remote-sized surface up to fill the local pane while a remote
    /// client owns the size. Without this the desktop pane shows a narrow
    /// terminal glued to one side, which reads as "the screen is broken".
    private func applyRemoteScale(width: CGFloat, height: CGFloat) {
        guard let layer, width > 0, height > 0 else { return }
        let scaleFactor = window?.backingScaleFactor ?? 2
        let pointWidth = width / scaleFactor
        let pointHeight = height / scaleFactor
        guard pointWidth > 0, pointHeight > 0,
              bounds.width > 0, bounds.height > 0 else { return }

        let factor = min(bounds.width / pointWidth, bounds.height / pointHeight)
        guard factor > 0 else { return }

        // Anchor top-left so the scaled terminal grows from the pane's corner
        // instead of drifting out of view.
        layer.anchorPoint = CGPoint(x: 0, y: 1)
        layer.position = CGPoint(x: 0, y: bounds.height)
        layer.transform = CATransform3DMakeScale(factor, factor, 1)
    }

    private func resetRemoteScale() {
        guard let layer else { return }
        layer.transform = CATransform3DIdentity
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    /// Track `NSWindow.didChangeOcclusionStateNotification` for the current window.
    private func updateOcclusionObserver(for window: NSWindow?) {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.syncSurfaceOcclusion()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            // View removed from window — pause Metal rendering to prevent
            // GPU/WindowServer stress from orphaned surfaces.
            metalLayer?.isHidden = true
            updateOcclusionObserver(for: nil)
            syncSurfaceOcclusion()
            return
        }
        updateOcclusionObserver(for: window)
        // View (re)attached to a window — only resume rendering if the host
        // considers this surface visible. Without this guard, a brief
        // metalLayer.isHidden=false would occur before updateNSView applies
        // the correct visibility, causing an unnecessary GPU render.
        metalLayer?.isHidden = !hostVisible
        syncSurfaceOcclusion()

        // Reattached to a window with an existing surface (SwiftUI recreated the wrapper).
        // Restore scale/size/focus — the surface and shell process are still alive.
        if let surface {
            lastSyncedScale = window.backingScaleFactor
            metalLayer.contentsScale = window.backingScaleFactor
            ghostty_surface_set_content_scale(surface, Double(window.backingScaleFactor), Double(window.backingScaleFactor))
            syncSurfaceSize(reason: "reattach", force: true)
            setupTrackingArea()
            // Only restore focus if the host considers this surface visible.
            // Hidden panes (background tab, maximized sibling) must not grab
            // focus or trigger ghostty rendering. And never steal focus from an
            // active text input: SwiftUI reparents this wrapper when overlay
            // chrome is inserted, so an unconditional refocus here yanked the
            // responder straight back out of the ⌘P quick-open field (and the
            // terminal search bar) the moment it opened.
            if hostVisible, TerminalFocusPolicy.shouldClaimFocus(in: window) {
                ghostty_surface_set_focus(surface, true)
                appManager?.activeSurface = surface
                window.makeFirstResponder(self)
            }
            needsDisplay = true
            return
        }

        // A previous attempt failed. Moving into a window is a genuinely new
        // one — surface creation needs a real window (it reads backingScaleFactor
        // for the Metal layer), and the conditions that break it are often
        // transient: the ghostty app still initialising, the Metal device
        // momentarily unavailable, memory pressure. Clear the failure and try
        // again. This runs only when the window changes, never per layout, so
        // a persistent failure cannot spin — it just re-posts the notice, and
        // the old one is removed first so they never stack.
        if surfaceCreationFailed {
            AppLogger.log("terminal", "retrying surface creation on reattach for pane %@", paneID.uuidString)
            surfaceCreationFailed = false
            failureNotice?.removeFromSuperview()
            failureNotice = nil
        }


        // First time — create a new surface.

        lastSyncedScale = window.backingScaleFactor
        metalLayer.contentsScale = window.backingScaleFactor

        var surfaceConfig = ghostty_surface_config_new()
        surfaceConfig.platform_tag = GHOSTTY_PLATFORM_MACOS
        surfaceConfig.platform = ghostty_platform_u(macos: ghostty_platform_macos_s(
            nsview: Unmanaged.passUnretained(self).toOpaque()
        ))
        surfaceConfig.userdata = Unmanaged.passUnretained(self).toOpaque()
        surfaceConfig.scale_factor = Double(window.backingScaleFactor)
        surfaceConfig.font_size = surfaceConfiguration.fontSize ?? 0
        surfaceConfig.wait_after_command = surfaceConfiguration.waitAfterCommand

        // All pointers stored in the C configuration remain alive through
        // ghostty_surface_new, which copies the values synchronously.
        var cStringStorage: [UnsafeMutablePointer<CChar>] = []
        defer {
            for pointer in cStringStorage {
                free(pointer)
            }
        }

        func makeCString(_ value: String?) -> UnsafeMutablePointer<CChar>? {
            guard let value else { return nil }
            let pointer = strdup(value)!
            cStringStorage.append(pointer)
            return pointer
        }

        surfaceConfig.working_directory = makeCString(surfaceConfiguration.workingDirectory)
            .map { UnsafePointer($0) }
        surfaceConfig.command = makeCString(surfaceConfiguration.command)
            .map { UnsafePointer($0) }
        surfaceConfig.initial_input = makeCString(surfaceConfiguration.initialInput)
            .map { UnsafePointer($0) }

        // Inject the host's shell-integration environment, then apply explicit
        // surface variables so the caller wins when a key is repeated.
        let resourcesPath = Bundle.main.resourceURL?
            .appendingPathComponent("ghostty-resources/terminfo").path
        var environmentVariables: [(key: String, value: String)] = []

        func setEnvironmentVariable(key: String, value: String) {
            if let index = environmentVariables.firstIndex(where: { $0.key == key }) {
                environmentVariables[index] = (key, value)
            } else {
                environmentVariables.append((key, value))
            }
        }

        // TERMINFO_DIRS: so the shell can find xterm-ghostty terminfo
        if let terminfoPath = resourcesPath {
            setEnvironmentVariable(key: "TERMINFO_DIRS", value: terminfoPath)
        }

        // GHOSTTY_SHELL_FEATURES: cursor shape + title + sudo terminfo.
        //
        // Deliberately NOT ssh-env / ssh-terminfo: Ghostty 1.4 rewrote SSH
        // integration so those features define a shell `ssh()` wrapper that
        // execs "$GHOSTTY_BIN_DIR/ghostty" +ssh. An embedder has no `ghostty`
        // CLI next to its bundle, so enabling them replaced the user's ssh with
        // a broken function ("no such file or directory: .../MacOS/ghostty").
        // Remote terminfo is handled by telling users to install it on the host
        // (see docs/features/001, "ssh 与 terminfo").
        setEnvironmentVariable(
            key: "GHOSTTY_SHELL_FEATURES",
            value: "cursor,sudo,title"
        )
        if RemoteAccess.isEnabled {
            // `openowl` run inside a pane talks to the app that owns the pane, even
            // when a dev build and the installed app are both running.
            setEnvironmentVariable(
                key: "OPENOWL_CONTROL_SOCKET",
                value: RemoteControlServer.socketPath
            )
            // Lets `openowl` recognise the pane it runs in and never attach to it.
            setEnvironmentVariable(key: "OPENOWL_PANE_ID", value: paneID.uuidString)
        }

        for item in surfaceConfiguration.environmentVariables {
            guard let separator = item.firstIndex(of: "=") else { continue }
            let key = String(item[..<separator])
            guard !key.isEmpty else { continue }
            let valueStart = item.index(after: separator)
            setEnvironmentVariable(key: key, value: String(item[valueStart...]))
        }

        var envVars: [ghostty_env_var_s] = environmentVariables.map { item in
            let keyPointer = makeCString(item.key)!
            let valuePointer = makeCString(item.value)!
            return ghostty_env_var_s(key: keyPointer, value: valuePointer)
        }
        envVars.withUnsafeMutableBufferPointer { buffer in
            surfaceConfig.env_vars = buffer.baseAddress
            surfaceConfig.env_var_count = buffer.count
            self.surface = ghostty_surface_new(self.ghosttyApp, &surfaceConfig)
        }

        guard surface != nil else {
            AppLogger.log("terminal", "ghostty_surface_new returned NULL for pane %@", paneID.uuidString)
            surfaceCreationFailed = true
            showFailureNotice()
            return
        }

        syncSurfaceSize(reason: "create", force: true)
        ghostty_surface_set_content_scale(surface, Double(window.backingScaleFactor), Double(window.backingScaleFactor))
        syncSurfaceOcclusion()

        if let surface {
            appManager?.register(surface: surface, for: paneID, view: self)
        }

        setupTrackingArea()
        window.makeFirstResponder(self)
    }

    override func removeFromSuperview() {
        // Don't free the surface here — SwiftUI's ForEach may dismantle and
        // recreate NSViewRepresentable wrappers during @Observable re-evaluation.
        // The surface stays alive so makeNSView can reuse this view later.
        // Explicit cleanup happens via destroySurface() when a pane is actually closed.
        super.removeFromSuperview()
    }

    /// Explicitly free the ghostty surface. Called only when the pane is
    /// permanently closed (not when SwiftUI temporarily removes the view).
    func destroySurface() {
        guard let surface else { return }
        appManager?.unregisterPane(paneID)
        ghostty_surface_free(surface)
        self.surface = nil
    }

    // MARK: - Public API

    /// Returns false when there is no surface to write to. The surface is only
    /// created in `viewDidMoveToWindow`, so a pane created moments earlier — the
    /// normal `make new tab` then `input text` script sequence — has none yet,
    /// and silently swallowing the text there made automation report success
    /// for a command that never ran.
    /// True when the surface exists and can never be created for this view, so
    /// callers can tell a permanent failure from "not attached yet" instead of
    /// telling an automation script to keep retrying forever.
    /// Shown in place of the terminal when the surface could not be created.
    /// Points at the log rather than restating the failure, because the useful
    /// detail (the ghostty error) is only there.
    private func showFailureNotice() {
        let notice = NSTextField(labelWithString:
            "Terminal failed to start.\nSee ~/Library/Logs/openOwl/openowl.log for details.")
        notice.alignment = .center
        notice.maximumNumberOfLines = 2
        notice.sizeToFit()
        notice.frame.origin = CGPoint(
            x: (bounds.width - notice.frame.width) / 2,
            y: (bounds.height - notice.frame.height) / 2
        )
        notice.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        addSubview(notice)
        failureNotice = notice
    }

    /// True while the last surface creation attempt failed. Creation is retried
    /// when the view is reattached to a window, but nothing an automation
    /// client can do will trigger that, so callers must not treat this as a
    /// "retry in a moment" state.
    var surfaceIsUnavailable: Bool { surfaceCreationFailed }

    @discardableResult
    func sendText(_ text: String) -> Bool {
        guard let surface else { return false }
        text.withCString { cstr in
            ghostty_surface_text(surface, cstr, UInt(text.utf8.count))
        }
        return true
    }

    /// Execute a ghostty keybinding action (e.g. "scroll_to_row:42")
    @discardableResult
    func performBindingAction(_ action: String) -> Bool {
        guard let surface else { return false }
        return ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
    }

    // MARK: - Edit Menu Actions

    @objc func copy(_ sender: Any?) {
        guard let surface else { return }
        let action = "copy_to_clipboard"
        if !ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)) {
            NSLog("openOwl: binding action failed action=%@", action)
        }
    }

    @objc func paste(_ sender: Any?) {
        pasteFromClipboard()
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        pasteFromClipboard()
    }

    private func pasteFromClipboard() {
        guard let surface else {
            NSLog("openOwl: paste skipped — surface is nil for pane %@", paneID.uuidString.prefix(8) as CVarArg)
            return
        }
        // Let libghostty drive pasting instead of injecting text ourselves. Its
        // paste path asks us for the clipboard with the MIME types the current
        // program can use (plain text normally, a MIME listing when the program
        // enabled Kitty paste events, i.e. mode 5522), applies bracketed paste
        // framing, and routes unsafe content through paste protection.
        let action = "paste_from_clipboard"
        if ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)) {
            return
        }
        // Fallback for the unlikely case the action isn't performable.
        let value = GhosttyAppManager.readPasteboardContent()
        guard !value.isEmpty else { return }
        value.withCString { ptr in
            ghostty_surface_paste_text(surface, ptr, UInt(value.utf8.count))
        }
    }

    /// Copy only makes sense with a selection, and libghostty owns the
    /// authoritative answer (1.4 exposes it directly instead of us inferring it
    /// from the scroll view).
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)):
            guard let surface else { return false }
            return ghostty_surface_has_selection(surface)
        default:
            return true
        }
    }

    @objc override func selectAll(_ sender: Any?) {
        guard let surface else { return }
        let action = "select_all"
        if !ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)) {
            NSLog("openOwl: binding action failed action=%@", action)
        }
    }

    // MARK: - First Responder

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        takeBackRemoteSizeIfOwned()
        if let surface {
            ghostty_surface_set_focus(surface, true)
            appManager?.activeSurface = surface
            onFocus?()
        }
        appManager?.noteKeyboardFocus(true, paneID: paneID)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        if let surface {
            ghostty_surface_set_focus(surface, false)
        }
        appManager?.noteKeyboardFocus(false, paneID: paneID)
        return super.resignFirstResponder()
    }

    // MARK: - Resize

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard !suppressFrameSizeSync, !inLiveResize else { return }
        syncSurfaceSize(reason: "setFrameSize")
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        resizeDebounceWork?.cancel()
        resizeDebounceWork = nil
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        syncSurfaceSize(reason: "live-resize-ended", force: true)
    }

    /// Synchronize the libghostty surface/PTY size with the current AppKit bounds.
    ///
    /// AppKit resize callbacks are not reliable enough on their own when SwiftUI
    /// temporarily hides panes by driving their host view to zero width (right-dock
    /// fullscreen, inactive tabs, maximized siblings). Hidden panes should keep
    /// their last usable PTY size; when they become visible again, callers force a
    /// resync against the settled bounds.
    func syncSurfaceSize(reason: String, force: Bool = false) {
        if force {
            resizeDebounceWork?.cancel()
            resizeDebounceWork = nil
            commitSurfaceSize(reason: reason)
        } else {
            guard !inLiveResize else { return }
            let fb = convertToBacking(bounds.size)
            let candidate = CGSize(width: floor(fb.width), height: floor(fb.height))
            if candidate == lastSyncedBackingSize { return }

            resizeDebounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.commitSurfaceSize(reason: reason)
            }
            resizeDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
        }
    }

    private func commitSurfaceSize(reason: String) {
        guard let surface else { return }
        if let owner = remoteSizeOwner {
            // A remote client owns the pty size; window layout must not override it.
            AppLogger.log(
                "resize-diag",
                "syncSurfaceSize skipped pane=%@ reason=%@ remote-owner=%dx%d",
                paneID.uuidString.prefix(8) as CVarArg,
                reason,
                owner.cols,
                owner.rows
            )
            return
        }
        let paneTag = paneID.uuidString.prefix(8) as CVarArg

        // Expected skips (hidden / zero-size during SwiftUI layout) are silent
        // unless the resize-diag tag is switched on — AppLogger owns that switch.
        func logSkip(_ detail: String) {
            AppLogger.log("resize-diag", "syncSurfaceSize skipped pane=%@ reason=%@ %@", paneTag, reason, detail)
        }

        guard hostVisible else { logSkip("hostVisible=false pts=\(bounds.size.width)x\(bounds.size.height)"); return }

        let pointSize = bounds.size
        guard pointSize.width > 1, pointSize.height > 1 else {
            logSkip("tiny pts=\(pointSize.width)x\(pointSize.height)"); return
        }

        let fbSize = convertToBacking(pointSize)
        guard fbSize.width > 1, fbSize.height > 1 else {
            logSkip("tiny px=\(Int(fbSize.width))x\(Int(fbSize.height))"); return
        }

        let backingSize = CGSize(width: floor(fbSize.width), height: floor(fbSize.height))
        guard backingSize != lastSyncedBackingSize else { return }

        ghostty_surface_set_size(surface, UInt32(backingSize.width), UInt32(backingSize.height))
        lastSyncedBackingSize = backingSize
        let after = ghostty_surface_size(surface)

        // Milestones always log under "resize"; every other frame goes to the
        // opt-in "resize-diag" tag. A reason keeps the same tag whether or not
        // the verbose switch is on, so grepping the log by tag stays reliable.
        let milestoneReasons: Set<String> = [
            "create", "reattach", "live-resize-ended", "resize-freeze-ended",
            "visibility-restored", "backing-change"
        ]
        AppLogger.log(milestoneReasons.contains(reason) ? "resize" : "resize-diag",
                      "syncSurfaceSize pane=%@ reason=%@ pts=%.1fx%.1f px=%.0fx%.0f cols=%d rows=%d window=%@",
                      paneTag,
                      reason,
                      pointSize.width, pointSize.height,
                      backingSize.width, backingSize.height,
                      Int(after.columns), Int(after.rows),
                      window == nil ? "nil" : "set")
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let window, let surface else { return }
        let newScale = window.backingScaleFactor
        guard newScale != lastSyncedScale else { return }
        lastSyncedScale = newScale
        metalLayer?.contentsScale = newScale
        ghostty_surface_set_content_scale(
            surface,
            Double(newScale),
            Double(newScale)
        )
        syncSurfaceSize(reason: "backing-change", force: true)
    }

    // MARK: - Keyboard Input

    override func keyDown(with event: NSEvent) {
        guard acceptsTerminalKeyboardInput else {
            super.keyDown(with: event)
            return
        }
        processTerminalKeyDown(event)
    }

    /// Shared key path for normal keyDown and monitor injection.
    private func processTerminalKeyDown(_ event: NSEvent) {
        takeBackRemoteSizeIfOwned()
        guard let surface else {
            interpretKeyEvents([event])
            return
        }

        let translationEvent = translatedKeyEvent(for: event, surface: surface)
        let action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS

        keyTextAccumulator = []
        defer { keyTextAccumulator = nil }

        let markedTextBefore = markedText.length > 0
        interpretKeyEvents([translationEvent])
        syncPreedit(clearIfNeeded: markedTextBefore)

        let acc = keyTextAccumulator ?? []
        if !acc.isEmpty {
            for text in acc {
                _ = keyAction(action, event: event, translationEvent: translationEvent, text: text)
            }
        } else if markedText.length > 0 || markedTextBefore {
            // Composing — skip keyAction. See class doc for workaround details.
        } else {
            _ = keyAction(
                action,
                event: event,
                translationEvent: translationEvent,
                text: GhosttyInput.ghosttyCharacters(from: translationEvent)
            )
        }
    }

    override func keyUp(with event: NSEvent) {
        _ = keyAction(GHOSTTY_ACTION_RELEASE, event: event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard surface != nil else {
            super.flagsChanged(with: event)
            return
        }

        if hasMarkedText() { return }

        let mod: UInt32
        switch event.keyCode {
        case 0x39: mod = GHOSTTY_MODS_CAPS.rawValue
        case 0x38, 0x3C: mod = GHOSTTY_MODS_SHIFT.rawValue
        case 0x3B, 0x3E: mod = GHOSTTY_MODS_CTRL.rawValue
        case 0x3A, 0x3D: mod = GHOSTTY_MODS_ALT.rawValue
        case 0x37, 0x36: mod = GHOSTTY_MODS_SUPER.rawValue
        default: return
        }

        let mods = GhosttyInput.ghosttyMods(event.modifierFlags)
        var action = GHOSTTY_ACTION_RELEASE
        if mods.rawValue & mod != 0 {
            let sidePressed: Bool
            switch event.keyCode {
            case 0x3C:
                sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERSHIFTKEYMASK) != 0
            case 0x3E:
                sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERCTLKEYMASK) != 0
            case 0x3D:
                sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
            case 0x36:
                sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERCMDKEYMASK) != 0
            default:
                sidePressed = true
            }
            if sidePressed {
                action = GHOSTTY_ACTION_PRESS
            }
        }

        _ = keyAction(action, event: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, let surface else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])

        // performKeyEquivalent traverses ALL NSViews in the window.
        // Only the first responder should claim terminal shortcuts —
        // this prevents stealing Cmd+V/C from TextFields.
        guard window?.firstResponder === self else { return false }

        // Intercept Escape early — SwiftUI/AppKit chrome can eat ESC before
        // keyDown. Only the active visible pane should claim it here.
        if event.keyCode == 53, flags.isEmpty || flags == .shift {
            guard acceptsTerminalKeyboardInput else { return false }
            AppLogger.log(
                "keyboard-routing",
                "native escape pane=%@ responder=TerminalNSView",
                paneID.uuidString.prefix(8) as CVarArg
            )
            keyDown(with: event)
            return true
        }

        // Intercept Cmd+V (paste) — direct text injection via ghostty_surface_text.
        // ghostty_surface_binding_action("paste_from_clipboard") requires an async
        // callback chain through read_clipboard_cb that depends on activeSurface
        // being set correctly; direct injection is more reliable.
        if flags == .command, event.charactersIgnoringModifiers == "v" {
            pasteFromClipboard()
            return true
        }

        // Intercept Cmd+C (copy)
        if flags == .command, event.charactersIgnoringModifiers == "c" {
            let action = "copy_to_clipboard"
            if !ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)) {
                NSLog("openOwl: Cmd+C copy action failed on surface")
            }
            return true
        }

        // Cmd+F: Terminal search
        if flags == .command, event.charactersIgnoringModifiers == "f" {
            NotificationCenter.default.post(
                name: .terminalSearch,
                object: nil,
                userInfo: ["paneID": paneID]
            )
            return true
        }

        // Let app-level shortcuts bypass the terminal so keyDown doesn't consume them.
        // Cmd+P: Quick Open
        if flags == .command, event.charactersIgnoringModifiers == "p" {
            NotificationCenter.default.post(name: .quickOpen, object: nil)
            return true
        }

        return false
    }

    /// Inject a key from the app-level NSEvent monitor. Unlike normal
    /// `keyDown`, firstResponder may still be a stale control when this runs —
    /// claim focus, then process without re-checking firstResponder identity
    /// (that double-check was the intermittent Escape drop).
    @discardableResult
    func handleMonitoredKeyDown(_ event: NSEvent) -> Bool {
        guard surface != nil else { return false }
        guard isEffectivelyVisible else { return false }
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        processTerminalKeyDown(event)
        return true
    }

    override func insertText(_ insertString: Any) {
        insertText(insertString, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    override func doCommand(by selector: Selector) {
        // Intentionally empty — prevents NSBeep for unhandled key commands.
    }

    // MARK: - Mouse Input

    override func mouseDown(with event: NSEvent) {
        guard let surface else { return }
        // Already first responder means becomeFirstResponder won't run again.
        takeBackRemoteSizeIfOwned()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let mods = GhosttyInput.modifierFlags(from: event)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, mods)
        _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, mods)
    }

    override func mouseUp(with event: NSEvent) {
        guard let surface else { return }
        let point = convert(event.locationInWindow, from: nil)
        let mods = GhosttyInput.modifierFlags(from: event)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, mods)
        _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, mods)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let surface else { return }
        let mods = GhosttyInput.modifierFlags(from: event)
        _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT, mods)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let surface else { return }
        let mods = GhosttyInput.modifierFlags(from: event)
        _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT, mods)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let surface else { return }
        let point = convert(event.locationInWindow, from: nil)
        let mods = GhosttyInput.modifierFlags(from: event)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, mods)
    }

    override func mouseMoved(with event: NSEvent) {
        guard let surface else { return }
        let point = convert(event.locationInWindow, from: nil)
        let mods = GhosttyInput.modifierFlags(from: event)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, mods)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let surface else { return }
        var scrollMods: Int32 = 0
        if event.hasPreciseScrollingDeltas {
            scrollMods |= 1
        }
        if event.momentumPhase != [] {
            if event.momentumPhase == .began {
                scrollMods |= (1 << 1)
            } else if event.momentumPhase == .changed {
                scrollMods |= (2 << 1)
            } else if event.momentumPhase == .ended {
                scrollMods |= (3 << 1)
            }
        }
        ghostty_surface_mouse_scroll(surface, event.scrollingDeltaX, event.scrollingDeltaY, scrollMods)
    }

    // MARK: - Drag & Drop

    private static let acceptedDropTypes: Set<NSPasteboard.PasteboardType> = [.fileURL, .URL, .string]

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        AppLogger.log("terminal-drop", "terminalview entered view=%@ types=%@",
                      ObjectIdentifier(self).debugDescription,
                      sender.draggingPasteboard.types?.map(\.rawValue).joined(separator: ",") ?? "nil")
        guard let types = sender.draggingPasteboard.types,
              !Set(types).isDisjoint(with: Self.acceptedDropTypes) else { return [] }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let types = sender.draggingPasteboard.types,
              !Set(types).isDisjoint(with: Self.acceptedDropTypes) else { return [] }
        return .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let types = sender.draggingPasteboard.types else { return false }
        return !Set(types).isDisjoint(with: Self.acceptedDropTypes)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        guard let surface else {
            AppLogger.log("terminal-drop", "perform rejected: no surface view=%@",
                          ObjectIdentifier(self).debugDescription)
            return false
        }

        let content: String?
        // Check file URLs FIRST: Finder puts both .fileURL (multi) and .URL (single, first only)
        // on the pasteboard when dragging multiple files. Reading .URL first would discard
        // all but the first file.
        if let fileURLs = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], !fileURLs.isEmpty {
            content = fileURLs
                .map { $0.standardizedFileURL.path }
                .uniquedPreservingOrder()
                .map(Self.shellEscapedPath)
                .joined(separator: " ")
        } else if let url = pb.string(forType: .URL) {
            // Non-file URL (e.g. http://) — escape as-is
            content = Self.shellEscapedPath(url)
        } else if let str = pb.string(forType: .string) {
            // Plain text — not escaped (user may be pasting a command)
            content = str
        } else {
            content = nil
        }

        guard let content, !content.isEmpty else {
            AppLogger.log("terminal-drop", "perform rejected: no usable content types=%@",
                          pb.types?.map(\.rawValue).joined(separator: ",") ?? "nil")
            return false
        }
        window?.makeFirstResponder(self)
        let payload = content + " "
        payload.withCString { cstr in
            ghostty_surface_text(surface, cstr, UInt(payload.utf8.count))
        }
        return true
    }

    // MARK: - Private Helpers

    /// Checks if this view is actually visible by walking the superview chain.
    /// SwiftUI's .opacity(0) sets alphaValue on an ancestor wrapper view.
    private var isEffectivelyVisible: Bool {
        var view: NSView? = self
        while let v = view {
            if v.isHidden || v.alphaValue < 0.01 { return false }
            view = v.superview
        }
        return true
    }

    private func setupTrackingArea() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea!)
    }

    /// Escape shell-sensitive characters with backslashes (matches Ghostty's Shell.escape).
    static let shellEscapeCharacters = "\\ ()[]{}<>\"'`!#$&;|*?\t"

    static func shellEscapedPath(_ path: String) -> String {
        var result = path
        for char in shellEscapeCharacters {
            result = result.replacingOccurrences(
                of: String(char),
                with: "\\\(char)"
            )
        }
        return result
    }

    private func keyAction(
        _ action: ghostty_input_action_e,
        event: NSEvent,
        translationEvent: NSEvent? = nil,
        text: String? = nil,
        composing: Bool = false
    ) -> Bool {
        guard let surface else { return false }

        var key = GhosttyInput.keyEvent(
            from: event,
            action: action,
            translationMods: translationEvent?.modifierFlags
        )
        key.composing = composing

        if let text, !text.isEmpty,
           let codepoint = text.utf8.first, codepoint >= 0x20 {
            return text.withCString { ptr in
                key.text = ptr
                return ghostty_surface_key(surface, key)
            }
        } else {
            return ghostty_surface_key(surface, key)
        }
    }

    private func translatedKeyEvent(for event: NSEvent, surface: ghostty_surface_t) -> NSEvent {
        let translationModsGhostty = GhosttyInput.eventModifierFlags(
            mods: ghostty_surface_key_translation_mods(
                surface,
                GhosttyInput.ghosttyMods(event.modifierFlags)
            )
        )
        var translationMods = event.modifierFlags
        for flag in [NSEvent.ModifierFlags.shift, .control, .option, .command] {
            if translationModsGhostty.contains(flag) {
                translationMods.insert(flag)
            } else {
                translationMods.remove(flag)
            }
        }
        if translationMods == event.modifierFlags {
            return event
        }
        return NSEvent.keyEvent(
            with: event.type,
            location: event.locationInWindow,
            modifierFlags: translationMods,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: event.characters(byApplyingModifiers: translationMods) ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        ) ?? event
    }

    private func syncPreedit(clearIfNeeded: Bool = true) {
        guard let surface else { return }
        if markedText.length > 0 {
            let str = markedText.string
            let len = str.utf8CString.count
            if len > 0 {
                str.withCString { ptr in
                    ghostty_surface_preedit(surface, ptr, UInt(len - 1))
                }
            }
        } else if clearIfNeeded {
            ghostty_surface_preedit(surface, nil, 0)
        }
    }
}

// MARK: - NSTextInputClient

extension TerminalNSView: NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        guard let surface else { return }
        let str: String
        switch string {
        case let attributed as NSAttributedString:
            str = attributed.string
        case let value as String:
            str = value
        default:
            return
        }

        unmarkText()

        if var accumulator = keyTextAccumulator {
            accumulator.append(str)
            keyTextAccumulator = accumulator
            return
        }

        // Direct text input outside keyDown flow (e.g. async IME commit)
        str.withCString { cstr in
            ghostty_surface_text(surface, cstr, UInt(str.utf8.count))
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        switch string {
        case let attributed as NSAttributedString:
            markedText = NSMutableAttributedString(attributedString: attributed)
        case let value as String:
            markedText = NSMutableAttributedString(string: value)
        default:
            return
        }

        if keyTextAccumulator == nil {
            syncPreedit()
        }
    }

    func unmarkText() {
        if markedText.length > 0 {
            markedText.mutableString.setString("")
            syncPreedit()
        }
    }

    func hasMarkedText() -> Bool { markedText.length > 0 }

    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }

    func markedRange() -> NSRange {
        guard markedText.length > 0 else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: 0, length: markedText.length)
    }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface, let window else { return .zero }
        var x: Double = 0, y: Double = 0, w: Double = 0, h: Double = 0
        ghostty_surface_ime_point(surface, &x, &y, &w, &h)
        let viewRect = NSRect(x: x, y: frame.size.height - y, width: w, height: h)
        let winRect = convert(viewRect, to: nil)
        return window.convertToScreen(winRect)
    }

    func characterIndex(for point: NSPoint) -> Int { 0 }
}

private extension Array where Element == String {
    func uniquedPreservingOrder() -> [String] {
        var seen = Set<String>()
        var output: [String] = []
        output.reserveCapacity(count)
        for value in self where seen.insert(value).inserted {
            output.append(value)
        }
        return output
    }
}
