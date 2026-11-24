import AppKit
import Darwin
import Observation

/// Manages the ghostty_app_t lifecycle and provides runtime callbacks.
/// Injected via .environment() throughout the SwiftUI view hierarchy.
@Observable
final class GhosttyAppManager {
    private(set) var isReady = false
    private(set) var error: String?

    private(set) var app: ghostty_app_t?
    @ObservationIgnored private var config: GhosttyConfig?
    // Internal bookkeeping — @ObservationIgnored prevents SwiftUI cascade:
    // without this, any surface register/unregister triggers view re-evaluation,
    // which recreates NSViewRepresentable wrappers, which creates MORE surfaces.
    @ObservationIgnored private var paneSurfaceMap: [UUID: ghostty_surface_t] = [:]
    @ObservationIgnored private var paneViewMap: [UUID: WeakTerminalView] = [:]
    @ObservationIgnored private var retainedTerminalViews: [UUID: TerminalNSView] = [:]
    @ObservationIgnored private var retainedScrollViews: [UUID: TerminalScrollView] = [:]

    /// Panes a remote client is attached to (REQ-010), keyed by pane. Published
    /// so the pane banner, status bar and settings can show the takeover.
    private(set) var remoteOwners: [UUID: RemoteOwner] = [:]

    /// Pane whose terminal view is first responder; nil while keyboard focus
    /// is elsewhere (inspector, a text field). Drives the main card's focus
    /// border (REQ-011).
    private(set) var keyboardFocusPaneID: UUID?

    func noteKeyboardFocus(_ focused: Bool, paneID: UUID) {
        if focused {
            keyboardFocusPaneID = paneID
        } else if keyboardFocusPaneID == paneID {
            keyboardFocusPaneID = nil
        }
    }

    private(set) var launchProfile = GhosttyLaunchProfile(
        configCommand: nil,
        fallbackShell: "/bin/zsh"
    )
    var onPaneTitleChanged: ((UUID, String) -> Void)?
    var onPanePwdChanged: ((UUID, String) -> Void)?
    /// OSC 9;4 progress, desktop notifications and command-finished reports,
    /// for agent status (REQ-005). Titles go through `onPaneTitleChanged`.
    var onPaneAgentSignal: ((UUID, AgentSignal) -> Void)?
    /// Called when ghostty wants to open a URL/path (cmd+click on a hyperlink
    /// or detected path). Return `true` if the host handled it (suppresses
    /// ghostty's default `NSWorkspace.open`); return `false` to let ghostty's
    /// system handler run.
    var onOpenUrl: ((String) -> Bool)?
    var onSearchEnd: ((UUID) -> Void)?
    var onSearchTotal: ((UUID, UInt?) -> Void)?
    var onSearchSelected: ((UUID, UInt?) -> Void)?

    /// Stores a reference to the active surface so clipboard callbacks can reach it.
    /// Updated when a TerminalNSView creates its surface.
    var activeSurface: ghostty_surface_t?

    /// Coalesces wakeup_cb → tick() dispatches. libghostty may fire wakeup hundreds of
    /// times per second during heavy TUI output; without coalescing, each one enqueues
    /// a separate main-queue block, saturating the main thread and delaying UI input.
    /// Guarded by `tickLock`; accessed from both the wakeup thread and the main thread.
    @ObservationIgnored private var tickScheduled = false
    @ObservationIgnored private var tickLock = os_unfair_lock_s()


    init() {
        initializeGhostty()
    }

    deinit {
        if let app {
            ghostty_app_free(app)
        }
    }

    private func initializeGhostty() {
        // Initialize the ghostty library
        var args: [UnsafeMutablePointer<CChar>?] = []
        let appName = strdup("openOwl")
        args.append(appName)

        let result = ghostty_init(1, &args)
        appName?.deallocate()

        guard result == GHOSTTY_SUCCESS else {
            error = "ghostty_init failed with code \(result)"
            return
        }

        // Create config
        config = GhosttyConfig()
        guard config?.config != nil else {
            error = "Failed to create ghostty config"
            return
        }
        launchProfile = GhosttyLaunchProfile(
            configCommand: config?.snapshot.command,
            fallbackShell: Self.detectFallbackShell()
        )
        NSLog(
            "openOwl: launch profile config-command=%@ fallback-shell=%@",
            launchProfile.configCommand ?? "<nil>",
            launchProfile.fallbackShell
        )

        // Setup runtime callbacks
        var runtime = ghostty_runtime_config_s()
        runtime.userdata = Unmanaged.passUnretained(self).toOpaque()
        runtime.supports_selection_clipboard = true

        runtime.wakeup_cb = { userdata in
            guard let userdata else { return }
            let manager = Unmanaged<GhosttyAppManager>.fromOpaque(userdata).takeUnretainedValue()
            manager.scheduleTick()
        }

        runtime.action_cb = { app, target, action in
            guard let app else { return false }
            guard let userdata = ghostty_app_userdata(app) else { return false }
            let manager = Unmanaged<GhosttyAppManager>.fromOpaque(userdata).takeUnretainedValue()
            return manager.handleAction(target: target, action: action)
        }

        // libghostty 1.4 clipboard contract: the read callback receives the MIME
        // types the terminal wants plus a `list` flag (Kitty clipboard mode 5522),
        // and must report whether the request is unsupported, unsatisfiable, or
        // started (completion deferred to `completeClipboardRequest`).
        runtime.read_clipboard_cb = { userdata, location, state, mimes, mimesLen, listOnly in
            // Clipboard callbacks get the *surface* userdata (the TerminalNSView
            // set in surfaceConfig.userdata), not the app's. `state` is bound to
            // that surface, so we must complete on it — not on whichever pane
            // `activeSurface` points at, which with split panes is often another.
            guard let userdata else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
            let view = Unmanaged<TerminalNSView>.fromOpaque(userdata).takeUnretainedValue()
            guard let manager = view.appManager, let triggeringSurface = view.surface else {
                return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
            }

            var requested: [String] = []
            if let mimes {
                for index in 0..<Int(mimesLen) {
                    guard let ptr = mimes[index] else { continue }
                    requested.append(String(cString: ptr))
                }
            }

            return manager.beginClipboardRead(
                surface: triggeringSurface,
                location: location,
                state: state,
                requestedMimes: requested,
                listOnly: listOnly
            )
        }

        // Reached only when libghostty decides the pending operation needs
        // explicit confirmation: paste protection tripped, or a program asked to
        // read the clipboard (`clipboard-read` defaults to ask).
        runtime.confirm_read_clipboard_cb = { userdata, confirm, state, kind in
            // Surface userdata, same as read_clipboard_cb above: capture the
            // requesting surface sync, verify it is alive async.
            guard let userdata else { return }
            let view = Unmanaged<TerminalNSView>.fromOpaque(userdata).takeUnretainedValue()
            guard let manager = view.appManager, let triggeringSurface = view.surface else { return }
            // Copy the payload before async dispatch — libghostty frees it once
            // this callback returns. `state` stays valid until we answer, which
            // is exactly what the confirmation flow is designed for.
            let pending = GhosttyAppManager.pendingConfirmation(from: confirm)
            let request = GhosttyAppManager.confirmationRequest(
                from: confirm,
                kind: kind,
                contents: pending.contents
            )
            DispatchQueue.main.async {
                guard manager.isSurfaceAlive(triggeringSurface) else { return }
                manager.presentClipboardConfirmation(request) { confirmed, remember in
                    guard manager.isSurfaceAlive(triggeringSurface) else { return }
                    if confirmed {
                        GhosttyAppManager.completeClipboardRequest(
                            surface: triggeringSurface,
                            contents: pending.contents,
                            available: pending.available,
                            state: state,
                            confirmed: true,
                            remember: remember
                        )
                    } else {
                        GhosttyAppManager.denyClipboardRequest(
                            surface: triggeringSurface,
                            state: state
                        )
                    }
                }
            }
        }

        runtime.write_clipboard_cb = { _, location, content, count, _ in
            guard let content, count > 0 else { return }
            let buffer = UnsafeBufferPointer(start: content, count: Int(count))
            let pasteboard = GhosttyClipboard.pasteboard(for: location) ?? NSPasteboard.general

            func write(_ value: String) {
                pasteboard.clearContents()
                pasteboard.setString(value, forType: .string)
            }

            // Find text/plain content, or fall back to first available.
            // Contents are binary-safe in 1.4: use the explicit length instead of
            // assuming a NUL terminator.
            var fallback: String?
            for item in buffer {
                guard let dataPtr = item.data else { continue }
                let value = String(decoding: Data(bytes: dataPtr, count: Int(item.len)), as: UTF8.self)

                if let mimePtr = item.mime {
                    let mime = String(cString: mimePtr)
                    if mime.hasPrefix("text/plain") {
                        write(value)
                        return
                    }
                }
                if fallback == nil { fallback = value }
            }

            if let fallback {
                write(fallback)
            }
        }

        runtime.close_surface_cb = { userdata, confirm in
            NSLog("ghostty: surface close requested")
        }

        // Create app
        app = ghostty_app_new(&runtime, config!.config)
        guard app != nil else {
            error = "Failed to create ghostty app"
            return
        }

        isReady = true
    }

    /// Called from wakeup_cb (any thread). Coalesces multiple wakeups into a single
    /// main-thread tick: if a tick is already scheduled, further wakeups are no-ops
    /// until it runs. Clearing the flag BEFORE running tick ensures we don't miss a
    /// wakeup that fires while tick is executing.
    func scheduleTick() {
        os_unfair_lock_lock(&tickLock)
        if tickScheduled {
            os_unfair_lock_unlock(&tickLock)
            return
        }
        tickScheduled = true
        os_unfair_lock_unlock(&tickLock)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.tickLock)
            self.tickScheduled = false
            os_unfair_lock_unlock(&self.tickLock)
            self.tick()
        }
    }

    /// Process pending ghostty events on the main thread.
    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    // MARK: - Background tick timer

    private var backgroundTickTimer: Timer?

    /// Ensure ghostty events (bell, title changes) are processed even when the app
    /// is inactive. macOS may delay DispatchQueue.main.async for background apps,
    /// so we run a low-frequency timer to call tick() while backgrounded.
    func startBackgroundTick() {
        guard backgroundTickTimer == nil else { return }
        backgroundTickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(backgroundTickTimer!, forMode: .common)
    }

    func stopBackgroundTick() {
        backgroundTickTimer?.invalidate()
        backgroundTickTimer = nil
    }

    func register(surface: ghostty_surface_t, for paneID: UUID, view: TerminalNSView) {
        paneSurfaceMap[paneID] = surface
        paneViewMap[paneID] = WeakTerminalView(view)
        retainedTerminalViews[paneID] = view
        activeSurface = surface
    }

    func registerScrollView(_ scrollView: TerminalScrollView, for paneID: UUID) {
        retainedScrollViews[paneID] = scrollView
    }

    func unregisterPane(_ paneID: UUID) {
        if let surface = paneSurfaceMap.removeValue(forKey: paneID), activeSurface == surface {
            activeSurface = nil
        }
        paneViewMap.removeValue(forKey: paneID)
    }

    /// Explicitly destroy a pane's terminal surface and release the retained view.
    /// Called when a pane is actually closed (not just hidden by SwiftUI lifecycle).
    func destroyPane(_ paneID: UUID) {
        if let view = retainedTerminalViews.removeValue(forKey: paneID) {
            view.destroySurface()
        }
        retainedScrollViews.removeValue(forKey: paneID)
        unregisterPane(paneID)
    }

    func terminalView(for paneID: UUID) -> TerminalNSView? {
        paneViewMap[paneID]?.value
    }

    func scrollView(for paneID: UUID) -> TerminalScrollView? {
        retainedScrollViews[paneID]
    }

    func focusPane(_ paneID: UUID) -> Bool {
        guard let view = paneViewMap[paneID]?.value else {
            paneViewMap.removeValue(forKey: paneID)
            return false
        }
        guard let window = view.window else { return false }
        window.makeKeyAndOrderFront(nil)
        return window.makeFirstResponder(view)
    }

    func ensurePaneFocused(_ paneID: UUID) {
        guard let surface = paneSurfaceMap[paneID] else { return }
        if activeSurface != surface {
            activeSurface = surface
        }
        _ = focusPane(paneID)
    }

    /// Surface stats for debug display: (total retained, currently rendering).
    var surfaceStats: (total: Int, active: Int) {
        let total = retainedTerminalViews.count
        let active = retainedTerminalViews.values.filter(\.isRenderingActive).count
        return (total, active)
    }

    /// Dump diagnostic info for debugging. Returns a string ready to paste.
    func diagnosticDump() -> String {
        var lines: [String] = []
        lines.append("=== openOwl Diagnostic ===")
        lines.append("Time: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("")

        // Metal surfaces
        let stats = surfaceStats
        lines.append("Metal Surfaces: \(stats.active) active / \(stats.total) total")
        for (paneID, view) in retainedTerminalViews {
            let state = view.isRenderingActive ? "ACTIVE" : "paused"
            let hasWindow = view.window != nil ? "in-window" : "detached"
            let hasSurface = paneSurfaceMap[paneID] != nil ? "surface-ok" : "no-surface"
            lines.append("  \(String(paneID.uuidString.prefix(8))) [\(state)] [\(hasWindow)] [\(hasSurface)]")
        }
        lines.append("")

        // Scroll views
        let scrollTotal = retainedScrollViews.count
        lines.append("Scroll Views: \(scrollTotal) retained")
        lines.append("")

        // Memory
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            lines.append("Memory: \(info.resident_size / 1_048_576) MB resident")
        } else {
            lines.append("Memory: unavailable (error \(result))")
        }
        lines.append("")
        lines.append("=== End Diagnostic ===")
        return lines.joined(separator: "\n")
    }

    func surface(for paneID: UUID) -> ghostty_surface_t? {
        paneSurfaceMap[paneID]
    }

    /// Returns whether libghostty believes quitting would terminate active work.
    func needsConfirmQuit() -> Bool {
        guard let app else { return false }
        return ghostty_app_needs_confirm_quit(app)
    }

    /// Whether the given surface is still registered (i.e. its pane hasn't been
    /// destroyed). Clipboard callbacks check this before calling
    /// `ghostty_surface_complete_clipboard_request` because the `state` pointer
    /// is surface-bound and becomes invalid once the surface is freed.
    func isSurfaceAlive(_ surface: ghostty_surface_t) -> Bool {
        paneSurfaceMap.values.contains(where: { $0 == surface })
    }

    // MARK: - Foreground Process

    /// Login shells and their friends. Showing one next to an idle prompt is
    /// noise, so the status bar treats them as "nothing running".
    private static let idleShellNames: Set<String> = [
        "zsh", "bash", "fish", "sh", "dash", "ksh", "mksh", "tcsh", "csh",
        "nu", "elvish", "xonsh", "pwsh"
    ]

    /// Name of the process running in the foreground of a pane's PTY, or nil when
    /// nothing but the shell is running. Backed by Ghostty 1.4's
    /// `ghostty_surface_foreground_pid`, so it follows job control correctly
    /// (no ps scraping).
    func foregroundProcessName(for paneID: UUID) -> String? {
        guard let surface = paneSurfaceMap[paneID] else { return nil }
        let pid = ghostty_surface_foreground_pid(surface)
        guard pid > 0 else { return nil }
        return Self.displayName(forForegroundPID: pid_t(pid))
    }

    /// Resolves a foreground pid to the name the status bar shows, treating a
    /// bare shell as "nothing running".
    static func displayName(forForegroundPID pid: pid_t) -> String? {
        guard let path = executablePath(pid: pid) else { return nil }
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, !idleShellNames.contains(name) else { return nil }

        // Agents installed under their own version directories report names like
        // "2.1.312" (Claude Code) or "node" (pi); prefer the agent behind it.
        if let agent = agentName(forExecutablePath: path) { return agent }
        // npm / bun installs (Codex) run as `node <script>`: the agent is in
        // the script's resolved path.
        if ["node", "bun"].contains(name),
           let script = scriptArgument(pid: pid),
           let agent = agentName(forExecutablePath: URL(fileURLWithPath: script).resolvingSymlinksInPath().path) {
            return agent
        }
        return name
    }

    static func scriptArgument(pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return scriptArgument(fromProcArgs: Array(buffer.prefix(size)))
    }

    /// argv[1] from a KERN_PROCARGS2 buffer: argc (Int32), the exec path,
    /// NUL padding, then argv[0], argv[1], … each NUL-terminated.
    static func scriptArgument(fromProcArgs data: [UInt8]) -> String? {
        guard data.count > 4 else { return nil }
        let argc = data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc >= 2 else { return nil }
        let fields = data.dropFirst(4).split(separator: 0)
        guard fields.count >= 3 else { return nil }
        return String(decoding: fields[fields.startIndex + 2], as: UTF8.self)
    }

    /// Which coding agent an executable path belongs to, when it is one.
    static func agentName(forExecutablePath path: String) -> String? {
        let lower = path.lowercased()
        let markers: [(String, String)] = [
            ("/.claude/", "claude"),
            ("/claude/", "claude"),
            ("/.codex/", "codex"),
            ("/codex/", "codex"),
            ("/.pi/", "pi"),
            ("/opencode/", "opencode"),
            ("/cursor-agent/", "cursor"),
            ("/aider/", "aider"),
            ("/gemini-cli/", "gemini")
        ]
        for (marker, name) in markers where lower.contains(marker) {
            return name
        }
        return nil
    }

    // MARK: - Remote Sessions (REQ-010)

    /// Surface geometry in cells, used by the control server to describe panes
    /// and to honour a remote client's size ownership.
    func remoteSurfaceSize(for paneID: UUID) -> (cols: Int, rows: Int)? {
        guard let surface = paneSurfaceMap[paneID] else { return nil }
        let size = ghostty_surface_size(surface)
        guard size.columns > 0, size.rows > 0 else { return nil }
        return (Int(size.columns), Int(size.rows))
    }

    /// A VT/ANSI rendering of the pane's visible screen, for remote mirrors.
    /// Nil when the surface is gone or the terminal has nothing to show yet.
    func remoteSnapshot(for paneID: UUID) -> (vt: String, cols: Int, rows: Int)? {
        guard let surface = paneSurfaceMap[paneID] else { return nil }
        let size = ghostty_surface_size(surface)
        let cols = Int(size.columns)
        let rows = Int(size.rows)
        guard cols > 0, rows > 0 else { return nil }

        // The active area: the `rows` rows the program is drawing into right
        // now. `screen` points start at the top of the scrollback, so on a pane
        // with history they returned its oldest lines; `viewport` would follow
        // the desktop user's scroll position.
        var selection = ghostty_selection_s()
        selection.rectangle = false
        selection.top_left = ghostty_point_s(
            tag: GHOSTTY_POINT_ACTIVE,
            coord: GHOSTTY_POINT_COORD_EXACT,
            x: 0,
            y: 0
        )
        selection.bottom_right = ghostty_point_s(
            tag: GHOSTTY_POINT_ACTIVE,
            coord: GHOSTTY_POINT_COORD_EXACT,
            x: UInt32(cols - 1),
            y: UInt32(rows - 1)
        )

        var text = ghostty_text_s()
        guard ghostty_surface_format_vt(surface, selection, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let pointer = text.text else { return nil }
        let vt = String(decoding: UnsafeRawBufferPointer(start: pointer, count: Int(text.text_len)), as: UTF8.self)
        return (vt, cols, rows)
    }

    /// Plain-text tail of the pane's screen (last `rows` rows), for the remote
    /// manager's live preview. Kept plain instead of VT so a preview box can be
    /// drawn without running a terminal parser in the client.
    func remotePreviewText(for paneID: UUID, lastRows: Int) -> [String]? {
        guard let surface = paneSurfaceMap[paneID] else { return nil }
        let size = ghostty_surface_size(surface)
        let cols = Int(size.columns)
        let rows = Int(size.rows)
        guard cols > 0, rows > 0 else { return nil }

        // Read the active area (not `screen`, which starts at the top of the
        // scrollback), then keep the bottom rows that actually have content.
        // Slicing by row index alone shows blank trailing rows, which is
        // exactly where the interesting output isn't.
        var selection = ghostty_selection_s()
        selection.rectangle = false
        selection.top_left = ghostty_point_s(
            tag: GHOSTTY_POINT_ACTIVE,
            coord: GHOSTTY_POINT_COORD_EXACT,
            x: 0,
            y: 0
        )
        selection.bottom_right = ghostty_point_s(
            tag: GHOSTTY_POINT_ACTIVE,
            coord: GHOSTTY_POINT_COORD_EXACT,
            x: UInt32(cols - 1),
            y: UInt32(rows - 1)
        )

        var text = ghostty_text_s()
        guard ghostty_surface_read_text(surface, selection, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let pointer = text.text else { return nil }

        let raw = String(
            decoding: UnsafeRawBufferPointer(start: pointer, count: Int(text.text_len)),
            as: UTF8.self
        )
        var lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                var value = line.replacingOccurrences(of: "\r", with: "")
                while value.hasSuffix(" ") { value.removeLast() }
                return value
            }
        // Drop only the trailing blank rows the screen always has below the
        // prompt; interior blanks are part of the layout and must survive.
        while lines.last?.isEmpty == true { lines.removeLast() }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        return Array(lines.suffix(max(1, lastRows)))
    }

    /// Hand pty size control to a remote client. Returns false when there is no
    /// view to drive (surface not created yet).
    @discardableResult
    func beginRemoteSize(paneID: UUID, cols: Int, rows: Int) -> Bool {
        guard let view = terminalView(for: paneID),
              view.beginRemoteSizeOwnership(cols: cols, rows: rows) else { return false }
        remoteOwners.record(paneID: paneID, cols: cols, rows: rows, pinned: false, now: Date())
        return true
    }

    /// A remote client watches the pane without taking its size (Pin desktop
    /// size). Returns false when the surface has no geometry yet.
    @discardableResult
    func beginRemoteView(paneID: UUID) -> Bool {
        guard let size = remoteSurfaceSize(for: paneID) else { return false }
        remoteOwners.record(paneID: paneID, cols: size.cols, rows: size.rows, pinned: true, now: Date())
        return true
    }

    /// The remote client left: drop the record and give the size back.
    func endRemoteSize(paneID: UUID) {
        remoteOwners[paneID] = nil
        terminalView(for: paneID)?.endRemoteSizeOwnership()
    }

    /// The person at the desk reclaims the pty size (Take back, a click or a
    /// keystroke in the pane). A pinned viewer never had the size, so it stays.
    /// The client keeps `ownsSize`; its next resize takes the size again.
    func takeBackRemoteSize(paneID: UUID) {
        guard remoteOwners[paneID]?.pinned == false else { return }
        endRemoteSize(paneID: paneID)
    }

    /// Paste text through libghostty's paste pipeline (bracketed paste + paste
    /// protection). Used by remote clients and by `openowl send`.
    func pasteText(_ text: String, into surface: ghostty_surface_t) {
        text.withCString { pointer in
            ghostty_surface_paste_text(surface, pointer, UInt(text.utf8.count))
        }
    }

    private static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(cString: buffer)
        return path.isEmpty ? nil : path
    }

    private func handleAction(target: ghostty_target_s, action: ghostty_action_s) -> Bool {
        // All callbacks are called synchronously — tick() already runs on the main
        // thread (via Timer or wakeup_cb). Using DispatchQueue.main.async would cause
        // macOS to delay delivery for backgrounded apps, breaking notifications.
        switch action.tag {
        case GHOSTTY_ACTION_SET_TITLE, GHOSTTY_ACTION_SET_TAB_TITLE:
            guard let title = titleFromAction(action) else { return false }
            guard let paneID = paneID(for: target) else { return false }
            AppLogger.log("agent-signal", "pane=\(paneID.uuidString) SET_TITLE \(title.debugDescription)")
            onPaneTitleChanged?(paneID, title)
            return false

        case GHOSTTY_ACTION_PROGRESS_REPORT:
            guard let paneID = paneID(for: target) else { return false }
            let report = action.action.progress_report
            AppLogger.log("agent-signal", "pane=\(paneID.uuidString) PROGRESS_REPORT state=\(report.state.rawValue) progress=\(report.progress)")
            switch report.state {
            case GHOSTTY_PROGRESS_STATE_INDETERMINATE:
                onPaneAgentSignal?(paneID, .progress(active: true))
            case GHOSTTY_PROGRESS_STATE_REMOVE:
                onPaneAgentSignal?(paneID, .progress(active: false))
            default:
                break
            }
            return false

        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            guard let paneID = paneID(for: target) else { return false }
            let note = action.action.desktop_notification
            let title = note.title.map { String(cString: $0) } ?? ""
            let body = note.body.map { String(cString: $0) } ?? ""
            AppLogger.log("agent-signal", "pane=\(paneID.uuidString) DESKTOP_NOTIFICATION title=\(title.debugDescription) body=\(body.debugDescription)")
            onPaneAgentSignal?(paneID, .notification(title: title, body: body))
            return false

        case GHOSTTY_ACTION_COMMAND_FINISHED:
            guard let paneID = paneID(for: target) else { return false }
            let finished = action.action.command_finished
            AppLogger.log("agent-signal", "pane=\(paneID.uuidString) COMMAND_FINISHED exit=\(finished.exit_code) durationNs=\(finished.duration)")
            onPaneAgentSignal?(paneID, .commandFinished)
            return false

        case GHOSTTY_ACTION_SHOW_CHILD_EXITED:
            // The pane's own process exited (`exit`, `exec`, a `--cmd` pane).
            // No shell is left to send COMMAND_FINISHED. Unhandled, so
            // libghostty still prints "Process exited" in the pane.
            guard let paneID = paneID(for: target) else { return false }
            AppLogger.log("agent-signal", "pane=\(paneID.uuidString) SHOW_CHILD_EXITED exit=\(action.action.child_exited.exit_code)")
            onPaneAgentSignal?(paneID, .commandFinished)
            return false

        case GHOSTTY_ACTION_PWD:
            guard let paneID = paneID(for: target) else { return false }
            guard let raw = action.action.pwd.pwd else { return true }
            let pwd = String(cString: raw)
            // file:// URI is allowed by OSC 7 — strip if present.
            let cleaned = pwd.hasPrefix("file://") ? String(pwd.dropFirst("file://".count)) : pwd
            onPanePwdChanged?(paneID, cleaned)
            return true

        case GHOSTTY_ACTION_OPEN_URL:
            guard let raw = action.action.open_url.url else { return false }
            // `len` is explicit: the payload is not guaranteed NUL-terminated.
            let urlString = String(
                decoding: UnsafeRawBufferPointer(
                    start: raw,
                    count: Int(action.action.open_url.len)
                ),
                as: UTF8.self
            )
            // If host claims it (file path → file explorer), tell ghostty
            // we handled it so it doesn't also fire NSWorkspace.open.
            if onOpenUrl?(urlString) ?? false { return true }

            // The host declined, so libghostty would fall back to its bare OS
            // opener. Terminal output is untrusted input: screen it (invisible
            // and bidi characters, executable local files, custom schemes) and
            // always claim the action so that fallback can never run.
            GhosttyOpenURLPolicy.handleUntrusted(urlString)
            return true

        case GHOSTTY_ACTION_SCROLLBAR:
            guard let paneID = paneID(for: target) else { return false }
            let v = action.action.scrollbar
            let state = TerminalScrollbarState(total: v.total, offset: v.offset, len: v.len)
            retainedScrollViews[paneID]?.updateScrollbar(state)
            return true

        case GHOSTTY_ACTION_CELL_SIZE:
            // Cell size is handled by ghostty internally. Previously used for
            // NSScrollView document height calculation, no longer needed.
            return true

        case GHOSTTY_ACTION_RING_BELL:
            AppLogger.log("agent-signal", "pane=\(paneID(for: target)?.uuidString ?? "nil") RING_BELL")
            // Swallowed on purpose: no coding agent rings it (REQ-005 §3), and
            // claiming it keeps libghostty from falling back to a system beep
            // when a stray BEL byte comes through the terminal.
            return true

        case GHOSTTY_ACTION_START_SEARCH:
            // Return false — we handle Cmd+F ourselves via performKeyEquivalent.
            // Ghostty triggers this when its own keybinding fires; we don't need it.
            return false

        case GHOSTTY_ACTION_END_SEARCH:
            guard let paneID = paneID(for: target) else { return false }
            onSearchEnd?(paneID)
            return true

        case GHOSTTY_ACTION_SEARCH_TOTAL:
            guard let paneID = paneID(for: target) else { return false }
            let raw = action.action.search_total.total
            let total: UInt? = raw >= 0 ? UInt(raw) : nil
            onSearchTotal?(paneID, total)
            return true

        case GHOSTTY_ACTION_SEARCH_SELECTED:
            guard let paneID = paneID(for: target) else { return false }
            let raw = action.action.search_selected.selected
            let selected: UInt? = raw >= 0 ? UInt(raw) : nil
            onSearchSelected?(paneID, selected)
            return true

        default:
            return false
        }
    }

    private func titleFromAction(_ action: ghostty_action_s) -> String? {
        let rawTitle: UnsafePointer<CChar>?
        switch action.tag {
        case GHOSTTY_ACTION_SET_TITLE:
            rawTitle = action.action.set_title.title
        case GHOSTTY_ACTION_SET_TAB_TITLE:
            rawTitle = action.action.set_tab_title.title
        default:
            rawTitle = nil
        }

        guard let rawTitle else { return nil }
        let title = String(cString: rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    private func paneID(for target: ghostty_target_s) -> UUID? {
        switch target.tag {
        case GHOSTTY_TARGET_SURFACE:
            return paneID(for: target.target.surface)

        case GHOSTTY_TARGET_APP:
            return paneID(for: activeSurface)

        default:
            return nil
        }
    }

    private func paneID(for surface: ghostty_surface_t?) -> UUID? {
        guard let surface else { return nil }
        for (paneID, mappedSurface) in paneSurfaceMap where mappedSurface == surface {
            return paneID
        }
        return nil
    }
}

struct GhosttyLaunchProfile {
    let configCommand: String?
    let fallbackShell: String

}

private final class WeakTerminalView {
    weak var value: TerminalNSView?

    init(_ value: TerminalNSView?) {
        self.value = value
    }
}

extension GhosttyAppManager {
    static func readPasteboardContent() -> String {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            return urls
                .map { $0.isFileURL ? TerminalNSView.shellEscapedPath($0.path) : $0.absoluteString }
                .joined(separator: " ")
        }
        return GhosttyClipboard.plainText(from: pb) ?? pb.string(forType: .string) ?? ""
    }
}

/// A remote client attached to a pane. `pinned` means the desktop kept its own
/// size and the client only watches; otherwise `cols`×`rows` is the remote
/// viewport the pty runs at.
struct RemoteOwner: Equatable {
    var cols: Int
    var rows: Int
    var since: Date
    var pinned: Bool
}

extension Dictionary where Key == UUID, Value == RemoteOwner {
    /// A resize from the client already attached keeps the original start time,
    /// so the banner counts from the attach, not from the last resize.
    mutating func record(paneID: UUID, cols: Int, rows: Int, pinned: Bool, now: Date) {
        self[paneID] = RemoteOwner(
            cols: cols,
            rows: rows,
            since: self[paneID]?.since ?? now,
            pinned: pinned
        )
    }
}

private extension GhosttyAppManager {
    static func detectFallbackShell() -> String {
        if let envShell = ProcessInfo.processInfo.environment["SHELL"], isExecutableFile(envShell) {
            return envShell
        }

        if let loginShell = loginShellPath(), isExecutableFile(loginShell) {
            return loginShell
        }

        return "/bin/zsh"
    }

    static func loginShellPath() -> String? {
        guard let passwd = getpwuid(getuid()) else { return nil }
        guard let shell = passwd.pointee.pw_shell else { return nil }
        let path = String(cString: shell)
        return path.isEmpty ? nil : path
    }

    static func isExecutableFile(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path)
    }
}
