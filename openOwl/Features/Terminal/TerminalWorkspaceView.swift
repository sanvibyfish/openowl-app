import AppKit
import SwiftUI

/// Private pasteboard type for in-app pane rearrangement.
let paneDragPasteboardType = NSPasteboard.PasteboardType("com.openowl.terminal.pane-drag")

struct TerminalWorkspaceView: View {
    let ghosttyApp: ghostty_app_t
    let isVisible: Bool

    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(ProjectStore.self) private var projectStore

    var body: some View {
        // Tabs live in the TabStrip above the card (REQ-011).
        ZStack {
            // Mount every terminal tab across namespaces — switching tabs
            // or projects is just an opacity flip, so SwiftUI never detaches
            // the inactive TerminalNSView from its window. Each pane's
            // metalLayer is hidden when its tab isn't active, so background
            // tabs don't render but their surfaces stay alive (and OSC 7
            // still updates their pwd).
            ForEach(workspace.tabs) { tab in
                let isActiveTab = tab.id == workspace.activeTabID
                TerminalTabContentView(
                    ghosttyApp: ghosttyApp,
                    tab: tab,
                    isWorkspaceVisible: isVisible && isActiveTab,
                    projectPath: cwdForActiveKind()
                )
                .opacity(isActiveTab ? 1 : 0)
                .allowsHitTesting(isActiveTab)
                .accessibilityHidden(!isVisible || !isActiveTab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            workspace.focusPaneHandler = { [weak ghosttyManager] paneID in
                DispatchQueue.main.async {
                    _ = ghosttyManager?.focusPane(paneID)
                }
            }
            connectSearchCallbacks()
            workspace.ensureInitialTab()
            focusCurrentPaneIfPossible()
        }
        .onChange(of: workspace.activeTabID) { _, _ in
            focusCurrentPaneIfPossible()
        }
        .onChange(of: isVisible) { _, _ in
            focusCurrentPaneIfPossible()
        }
        .onReceive(NotificationCenter.default.publisher(for: .terminalSearch)) { notification in
            guard let paneID = notification.userInfo?["paneID"] as? UUID else { return }
            workspace.startSearch(paneID: paneID)
        }
    }

    private func connectSearchCallbacks() {
        ghosttyManager.onSearchEnd = { [weak workspace] paneID in
            workspace?.endSearch(paneID: paneID)
        }
        ghosttyManager.onSearchTotal = { [weak workspace] paneID, total in
            workspace?.paneSearchStates[paneID]?.total = total
        }
        ghosttyManager.onSearchSelected = { [weak workspace] paneID, selected in
            workspace?.paneSearchStates[paneID]?.selected = selected
        }
    }

    private func focusCurrentPaneIfPossible() {
        guard isVisible else { return }
        guard let activeTabID = workspace.activeTabID else { return }
        guard let tab = workspace.tabs.first(where: { $0.id == activeTabID }) else { return }
        guard let paneID = tab.focusedPaneID ?? tab.splitTree.firstPaneID else { return }

        DispatchQueue.main.async {
            _ = ghosttyManager.focusPane(paneID)
        }
    }

    /// Resolve the working directory for new panes based on what's selected in the
    /// sidebar — project-bound panes inherit the project URL, free terminals get
    /// the user's home directory (matching ghostty's default).
    private func cwdForActiveKind() -> String? {
        switch projectStore.activeKind {
        case .project:
            return projectStore.activeProjectURL?.path
        case .freeTerminal:
            return FileManager.default.homeDirectoryForCurrentUser.path
        case .none:
            return nil
        }
    }
}

/// Flat layout: all panes are positioned absolutely within a GeometryReader.
/// This prevents SwiftUI from destroying/recreating terminal views when the
/// split tree structure changes (add/remove/move splits). Each pane is its own
/// card (REQ-011), `AppSpacing.cardGutter` apart.
private struct TerminalTabContentView: View {
    let ghosttyApp: ghostty_app_t
    let tab: TerminalTabState
    let isWorkspaceVisible: Bool
    let projectPath: String?

    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(GhosttyAppManager.self) private var ghosttyManager

    var body: some View {
        let paneIDs = tab.splitTree.allPaneIDs
        let isMultiPane = paneIDs.count > 1
        let isMaximized = workspace.maximizedPaneID != nil
            && paneIDs.contains(where: { $0 == workspace.maximizedPaneID })

        GeometryReader { geometry in
            let size = geometry.size
            let bounds = CGRect(origin: .zero, size: size)
            let frames = tab.splitTree.paneCardFrames(in: bounds, gap: AppSpacing.cardGutter)
            let dividers = tab.splitTree.dividerInfos(in: bounds)
            let focusedPaneID = tab.focusedPaneID ?? tab.splitTree.firstPaneID

            ZStack(alignment: .topLeading) {
                // One card per pane, absolutely positioned.
                ForEach(paneIDs, id: \.self) { paneID in
                    let isMaximizedPane = isMaximized && paneID == workspace.maximizedPaneID
                    let isHiddenByMaximize = isMaximized && paneID != workspace.maximizedPaneID
                    let isPaneVisible = isWorkspaceVisible && !isHiddenByMaximize
                    // Maximized pane fills the entire bounds; others keep their normal frame
                    let frame = isMaximizedPane ? bounds : (frames[paneID] ?? .zero)

                    VStack(spacing: 0) {
                        PaneCardHeader(
                            tab: tab,
                            paneID: paneID,
                            isMultiPane: isMultiPane,
                            isMaximized: isMaximized,
                            isVisible: isPaneVisible
                        )

                        TerminalPanel(
                            ghosttyApp: ghosttyApp,
                            paneID: paneID,
                            isVisible: isPaneVisible,
                            workingDirectory: projectPath,
                            launchConfiguration: workspace.launchConfiguration(for: paneID),
                            onFocus: {
                                DispatchQueue.main.async {
                                    workspace.focusPane(paneID)
                                }
                            }
                        )
                        // Over the terminal, not in the stack: the banner must
                        // not shrink the pane while the desktop keeps its size.
                        .overlay {
                            RemoteTakeoverOverlay(paneID: paneID, isCompact: paneID != focusedPaneID)
                        }
                        // Search overlay is the outermost overlay so it renders above
                        // terminal content and receives clicks.
                        .overlay(alignment: .topTrailing) {
                            let isFocused = workspace.isFocusedPane(paneID, in: tab.id)
                            TerminalSearchOverlay(paneID: paneID, isFocused: isFocused)
                        }
                    }
                    .frame(width: max(frame.width, 1), height: max(frame.height, 1))
                    .background(AppPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius, style: .continuous))
                    .overlay { PaneCardChrome(paneID: paneID) }
                    .animation(.easeInOut(duration: 0.15), value: isMaximized)
                    // File drops are handled at the AppKit level by TerminalScrollView
                    // (registerForDraggedTypes + performDragOperation).
                    // A SwiftUI-level .onDrop + .contentShape(Rectangle()) here would
                    // create a full-pane hit target that blocks mouse events (selection,
                    // click-to-focus) from reaching the TerminalNSView below.
                    .opacity(isHiddenByMaximize ? 0 : 1)
                    .allowsHitTesting(!isHiddenByMaximize)
                    .accessibilityHidden(isHiddenByMaximize)
                    .position(x: frame.midX, y: frame.midY)
                    .zIndex(isMaximizedPane ? 2 : 0)
                }

                // Dividers sit in the gap between cards (hidden when maximized).
                if !isMaximized {
                    ForEach(dividers) { divider in
                        let isH = divider.axis == .horizontal
                        let thickness = AppSpacing.cardGutter
                        SplitDividerView(axis: divider.axis, hitAreaThickness: thickness)
                            .frame(
                                width: isH ? thickness : divider.frame.width,
                                height: isH ? divider.frame.height : thickness
                            )
                            .position(x: divider.frame.midX, y: divider.frame.midY)
                            .zIndex(1)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("splitContainer"))
                                .onChanged { value in
                                    let pos = isH ? value.location.x : value.location.y
                                    let origin = isH ? divider.splitRect.minX : divider.splitRect.minY
                                    let splitSize = isH ? divider.splitRect.width : divider.splitRect.height
                                    guard splitSize > 1 else { return }
                                    workspace.updateSplitRatio(
                                        firstPaneID: divider.firstPaneID,
                                        secondPaneID: divider.secondPaneID,
                                        newRatio: (pos - origin) / splitSize
                                    )
                                }
                            )
                            .onTapGesture(count: 2) {
                                workspace.equalizeSplits()
                            }
                    }
                }

                // Drop-zone highlight host — topmost, drawn directly by AppKit.
                // A SwiftUI overlay can't show it: view updates are frozen for
                // the whole NSDraggingSession, so dropEntered/dropUpdated writes
                // never re-render an overlay. Mutating this NSView's layers
                // bypasses SwiftUI and renders immediately.
                DragZoneHighlightHostView(tabID: tab.id)
                    .frame(width: bounds.width, height: bounds.height)
                    .allowsHitTesting(false)
            }
            .coordinateSpace(name: "splitContainer")
        }
    }

}

private struct SplitDividerView: View {
    let axis: TerminalSplitAxis
    let hitAreaThickness: CGFloat

    @State private var isHovered = false

    var body: some View {
        let isHorizontal = axis == .horizontal

        ZStack {
            // Hit area (invisible, wider for easier grabbing)
            Rectangle()
                .fill(Color.clear)
                .frame(
                    width: isHorizontal ? hitAreaThickness : nil,
                    height: isHorizontal ? nil : hitAreaThickness
                )
                .contentShape(Rectangle())

            // Visual line, on hover only: the gap between cards is the divider.
            Rectangle()
                .fill(isHovered ? AppPalette.accent.opacity(0.7) : Color.clear)
                .frame(
                    width: isHorizontal ? 1 : nil,
                    height: isHorizontal ? nil : 1
                )
        }
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                NSCursor.setCursor(for: axis)
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

private extension NSCursor {
    static func setCursor(for axis: TerminalSplitAxis) {
        switch axis {
        case .horizontal:
            NSCursor.resizeLeftRight.set()
        case .vertical:
            NSCursor.resizeUpDown.set()
        }
    }
}

/// AppKit-hosted drop-zone highlight for pane rearrangement.
///
/// SwiftUI overlays are frozen for the whole `NSDraggingSession`: state writes
/// from `DropDelegate` callbacks never reach the SwiftUI layer, so a SwiftUI
/// highlight can never appear mid-drag. This view sidesteps SwiftUI entirely —
/// the drag callbacks mutate its CALayers directly, which AppKit renders
/// immediately even while the dragging session owns the event loop.
final class DragZoneHighlightNSView: NSView {
    weak var workspace: TerminalWorkspaceStore?
    var tabID: UUID?

    private let fillLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        // Top-left origin, matching SwiftUI's paneCardFrames coordinates.
        wantsLayer = true

        fillLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        fillLayer.cornerRadius = 6
        fillLayer.isHidden = true

        borderLayer.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        borderLayer.lineWidth = 2
        borderLayer.lineDashPattern = [6, 4]
        borderLayer.fillColor = nil
        borderLayer.isHidden = true

        layer?.addSublayer(fillLayer)
        layer?.addSublayer(borderLayer)
    }

    func show(zone: PaneDropZone, targetPaneID: UUID) {
        guard let workspace, let tabID,
              let tab = workspace.tabs.first(where: { $0.id == tabID }),
              let frame = tab.splitTree.paneCardFrames(in: bounds, gap: AppSpacing.cardGutter)[targetPaneID] else {
            hide()
            return
        }

        let rect: CGRect
        switch zone {
        case .left:   rect = CGRect(x: frame.minX, y: frame.minY, width: frame.width * 0.5, height: frame.height)
        case .right:  rect = CGRect(x: frame.midX, y: frame.minY, width: frame.width * 0.5, height: frame.height)
        case .top:    rect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height * 0.5)
        case .bottom: rect = CGRect(x: frame.minX, y: frame.midY, width: frame.width, height: frame.height * 0.5)
        case .center: rect = frame.insetBy(dx: frame.width * 0.12, dy: frame.height * 0.12)
        }

        let inset = rect.insetBy(dx: 3, dy: 3)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = inset
        borderLayer.frame = bounds
        borderLayer.path = CGPath(roundedRect: inset, cornerWidth: 6, cornerHeight: 6, transform: nil)
        fillLayer.isHidden = false
        borderLayer.isHidden = false
        CATransaction.commit()
    }

    func hide() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.isHidden = true
        borderLayer.isHidden = true
        CATransaction.commit()
    }

    /// Top-left origin, matching SwiftUI's paneCardFrames coordinates.
    override var isFlipped: Bool { true }

    /// Pure overlay — never intercept mouse events.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct DragZoneHighlightHostView: NSViewRepresentable {
    let tabID: UUID

    @Environment(TerminalWorkspaceStore.self) private var workspace

    func makeNSView(context: Context) -> DragZoneHighlightNSView {
        let view = DragZoneHighlightNSView()
        view.workspace = workspace
        view.tabID = tabID
        workspace.registerDropHighlight(view, forTab: tabID)
        return view
    }

    func updateNSView(_ nsView: DragZoneHighlightNSView, context: Context) {
        nsView.workspace = workspace
    }
}

/// Header of a pane card (REQ-011): terminal icon, the pane's title, its
/// cwd, the branch chip when it fits, and split buttons for this pane (on
/// the focused pane, and on any pane while hovered).
///
/// The bar is the pane's handle: click focuses, double-click maximizes or
/// restores, drag rearranges. Interaction lives in AppKit
/// (`PaneHandleNSView`) behind the bar; everything but the buttons ignores
/// hits so the clicks reach it. SwiftUI's `.onTapGesture(count: 2)` +
/// `.onDrag` cannot coexist — the tap gesture delays mouseDown and breaks the
/// drag session. A plain NSView overlay with `NSClickGestureRecognizer` also
/// fails to receive clicks under SwiftUI's hosting hit-testing. Owning
/// mouseDown/mouseDragged ourselves (same pattern as ghostty's
/// SurfaceDragSource) gives reliable double-click and a proper
/// `NSDraggingSession` end callback so cancelled drags clear state.
private struct PaneCardHeader: View {
    let tab: TerminalTabState
    let paneID: UUID
    let isMultiPane: Bool
    let isMaximized: Bool
    let isVisible: Bool

    @State private var isHovered = false
    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(GitChangesStore.self) private var gitStore

    var body: some View {
        let pwd = workspace.panePwds[paneID]
        let showsSplitButtons = isHovered || workspace.isFocusedPane(paneID, in: tab.id)

        HStack(spacing: 8) {
            Group {
                Image(systemName: "terminal")
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.textFaint)

                Text(workspace.displayTitle(forPane: paneID, in: tab))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppPalette.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)

                if let pwd {
                    Text((pwd as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12))
                        .foregroundStyle(AppPalette.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(-1)
                }

                Spacer(minLength: 8)

                if let branch = gitStore.statusSnapshot?.branch {
                    // Whole chip or nothing; the cwd gives way first.
                    ViewThatFits(in: .horizontal) {
                        BranchChip(branch: branch)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            .allowsHitTesting(false)

            Group {
                SidebarIconButton(systemImage: "square.split.2x1", help: "Split Right (⌘D)") {
                    workspace.split(paneID: paneID, direction: .right)
                }
                SidebarIconButton(systemImage: "square.split.1x2", help: "Split Down (⇧⌘D)") {
                    workspace.split(paneID: paneID, direction: .down)
                }
                // Same as ⌘W on a split pane: closes this pane, the tab stays.
                if isMultiPane {
                    SidebarIconButton(systemImage: "xmark", help: "Close Pane (⌘W)") {
                        workspace.closePane(paneID)
                    }
                }
            }
            .opacity(showsSplitButtons ? 1 : 0)
            .allowsHitTesting(showsSplitButtons)
            .accessibilityHidden(!showsSplitButtons)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: AppSpacing.cardHeaderHeight)
        .background {
            PaneHandleInteractionView(
                paneID: paneID,
                canDrag: isMultiPane && !isMaximized,
                isVisible: isVisible,
                isHovered: $isHovered,
                onClick: { _ = ghosttyManager.focusPane(paneID) }
            )
            .help(helpText(pwd: pwd))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isMaximized ? "Restore split" : "Maximize pane")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                workspace.toggleMaximizeCurrentPane(paneID: paneID)
            }
            .accessibilityHidden(!isMultiPane)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }

    private func helpText(pwd: String?) -> String {
        var lines: [String] = []
        if let pwd { lines.append(pwd) }
        if isMultiPane {
            lines.append(isMaximized
                         ? "Double-click to restore split (⇧⌘↩)"
                         : "Double-click to maximize (⇧⌘↩) · drag to move pane")
        }
        return lines.joined(separator: "\n")
    }
}

private struct BranchChip: View {
    let branch: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11))
            Text(branch)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(AppPalette.textMuted)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(shape.fill(AppPalette.hover))
        .overlay(shape.strokeBorder(AppPalette.border, lineWidth: 1))
    }
}

/// Border + 3pt outer ring of a pane card (REQ-011): accent while the pane's
/// terminal has keyboard focus, teal while a remote client drives it. Reads
/// the ghostty manager itself so focus moves re-render only this overlay.
private struct PaneCardChrome: View {
    let paneID: UUID

    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Chrome {
        case idle
        case focused
        case remote
    }

    var body: some View {
        let chrome: Chrome = ghosttyManager.remoteOwners[paneID] != nil
            ? .remote
            : ghosttyManager.keyboardFocusPaneID == paneID ? .focused : .idle

        ZStack {
            // Outside the border, drawn in the gutter.
            RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius + 3, style: .continuous)
                .strokeBorder(ringColor(chrome), lineWidth: 3)
                .padding(-3)
            RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius, style: .continuous)
                .strokeBorder(borderColor(chrome), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .animation(AppMotion.focus.animation(reduceMotion: reduceMotion), value: chrome)
    }

    private func borderColor(_ chrome: Chrome) -> Color {
        switch chrome {
        case .idle: return AppPalette.border
        case .focused: return AppPalette.accent.opacity(0.5)
        case .remote: return AppPalette.remoteBorder
        }
    }

    private func ringColor(_ chrome: Chrome) -> Color {
        switch chrome {
        case .idle: return .clear
        case .focused: return AppPalette.accent.opacity(0.08)
        case .remote: return AppPalette.remote.opacity(0.1)
        }
    }
}

private struct PaneHandleInteractionView: NSViewRepresentable {
    let paneID: UUID
    let canDrag: Bool
    let isVisible: Bool
    @Binding var isHovered: Bool
    let onClick: () -> Void

    @Environment(TerminalWorkspaceStore.self) private var workspace

    func makeNSView(context: Context) -> PaneHandleNSView {
        let view = PaneHandleNSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: PaneHandleNSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: PaneHandleNSView) {
        view.paneID = paneID
        view.canDrag = canDrag
        view.workspace = workspace
        view.setPaneDropEnabled(isVisible && canDrag)
        view.onHoverChanged = { hovering in
            isHovered = hovering
        }
        view.onClick = onClick
    }
}

/// AppKit hit target for the pane card header.
private final class PaneHandleNSView: NSView, NSDraggingSource {
    /// Ignore sub-threshold jitter so a double-click still registers.
    private static let dragThreshold: CGFloat = 4

    var paneID: UUID = UUID()
    /// Off with a single pane or while maximized: nothing to rearrange.
    var canDrag: Bool = false
    weak var workspace: TerminalWorkspaceStore?
    var onHoverChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    private var dragSessionActive = false
    private var paneDropEnabled = false
    private var mouseDownEvent: NSEvent?
    private var mouseDownLocation: NSPoint = .zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setPaneDropEnabled(_ enabled: Bool) {
        guard paneDropEnabled != enabled else { return }
        paneDropEnabled = enabled
        if enabled {
            registerForDraggedTypes([paneDragPasteboardType])
        } else {
            unregisterDraggedTypes()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            mouseDownEvent = nil
            AppLogger.log("pane-drag", "handle double-click pane=%@", paneID.uuidString)
            workspace?.toggleMaximizeCurrentPane(paneID: paneID)
            return
        }
        mouseDownEvent = event
        mouseDownLocation = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard canDrag, !dragSessionActive,
              let mouseDownEvent, let workspace else { return }

        let loc = event.locationInWindow
        let distance = hypot(loc.x - mouseDownLocation.x, loc.y - mouseDownLocation.y)
        guard distance >= Self.dragThreshold else { return }

        workspace.draggingPaneID = paneID
        AppLogger.log("pane-drag", "drag started pane=%@", paneID.uuidString)

        let pbItem = NSPasteboardItem()
        pbItem.setString(paneID.uuidString, forType: paneDragPasteboardType)
        let item = NSDraggingItem(pasteboardWriter: pbItem)
        item.setDraggingFrame(bounds, contents: nil)

        self.mouseDownEvent = nil
        dragSessionActive = true
        let session = beginDraggingSession(with: [item], event: mouseDownEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    override func mouseUp(with event: NSEvent) {
        // Still set: a click that didn't turn into a drag or a double-click.
        if mouseDownEvent != nil {
            onClick?()
        }
        mouseDownEvent = nil
    }

    // MARK: NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        dragSessionActive = false
        // Success path: TerminalScrollView already cleared state.
        // Cancel / outside / back-on-source: clear here so drop overlays unmount.
        workspace?.cancelDragIfActive()
    }

    // MARK: NSDraggingDestination

    private func canAcceptPaneDrop(_ sender: NSDraggingInfo) -> Bool {
        guard paneDropEnabled,
              sender.draggingPasteboard.types?.contains(paneDragPasteboardType) == true,
              let sourceID = workspace?.draggingPaneID else { return false }
        return sourceID != paneID
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptPaneDrop(sender), let workspace else { return [] }
        workspace.dragOverPaneID = paneID
        workspace.dropZone = .center
        workspace.showDropHighlight(targetPaneID: paneID, zone: .center)
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        canAcceptPaneDrop(sender) ? .move : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard let workspace, workspace.dragOverPaneID == paneID else { return }
        workspace.dragOverPaneID = nil
        workspace.dropZone = nil
        workspace.hideDropHighlight()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        canAcceptPaneDrop(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard canAcceptPaneDrop(sender), let workspace,
              let sourceID = workspace.draggingPaneID else { return false }
        AppLogger.log("pane-drag", "performDrop source=%@ target=%@ zone=center",
                      sourceID.uuidString, paneID.uuidString)
        workspace.movePaneToTarget(sourceID: sourceID, targetID: paneID, zone: .center)
        workspace.draggingPaneID = nil
        workspace.dragOverPaneID = nil
        workspace.dropZone = nil
        workspace.hideDropHighlight()
        return true
    }
}

// Old recursive TerminalSplitNodeView and SplitContainerView removed.
// Replaced by flat layout in TerminalTabContentView above.
