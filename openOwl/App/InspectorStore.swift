import CoreGraphics
import Foundation
import Observation

enum InspectorTab: String, CaseIterable, Hashable, Identifiable {
    case files
    case changes

    /// Reads the persisted tab. Before REQ-011 the Changes tab was stored as "git".
    init?(persisted raw: String) {
        if raw == "git" {
            self = .changes
        } else {
            self.init(rawValue: raw)
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: return "Files"
        case .changes: return "Changes"
        }
    }

    var systemImage: String {
        switch self {
        case .files: return "folder"
        case .changes: return "point.bottomleft.forward.to.point.topright.scurvepath"
        }
    }
}

/// Open state, tab and width of the inspector panel right of the main card
/// (REQ-011). Toggled from the Files / Changes buttons in the tab row and
/// ⌘⇧E / ⌘⇧G.
@MainActor
@Observable
final class InspectorStore {
    static let defaultWidth: CGFloat = AppSpacing.inspectorWidth
    static let widthRange: ClosedRange<CGFloat> = AppSpacing.inspectorWidthRange
    /// Until T4 / T5 move the editor and diff into the main card they still
    /// render inside the inspector, which then needs room for both columns.
    static let minWidthWithDetail: CGFloat = 520
    /// Cap relative to the main column, so a small window keeps a usable card.
    static let maxWidthFraction: CGFloat = 0.55

    private static let keyExpanded = "openowl.rightDock.isExpanded"
    private static let keyActiveTab = "openowl.rightDock.activeTab"
    private static let keyWidth = "openowl.rightDock.width"
    private static let keyFilesShowsEditor = "openowl.rightDock.files.showsEditor"
    private static let keyFilesShowsTree = "openowl.rightDock.files.showsTree"
    private static let keyGitShowsDiff = "openowl.rightDock.git.showsDiff"

    var isExpanded: Bool {
        didSet {
            UserDefaults.standard.set(isExpanded, forKey: Self.keyExpanded)
            if !isExpanded {
                endInteractiveResize()
                isFullscreen = false
            }
            startResizeAnimation()
        }
    }

    var activeTab: InspectorTab {
        didSet { UserDefaults.standard.set(activeTab.rawValue, forKey: Self.keyActiveTab) }
    }

    var width: CGFloat {
        didSet { UserDefaults.standard.set(Double(width), forKey: Self.keyWidth) }
    }

    /// Inspector covers the main card. Session-scoped — not persisted.
    /// Interim until T4 / T5: only offered while the editor or diff is shown.
    var isFullscreen: Bool = false {
        didSet {
            if isFullscreen { endInteractiveResize() }
            startResizeAnimation()
        }
    }

    /// True only during the ~400ms window after the panel starts opening or
    /// closing. TerminalPanel freezes the terminal's pty size meanwhile so the
    /// grid does not reflow on every animation frame, then resizes once.
    private(set) var isAnimating: Bool = false
    private var animationTimer: DispatchWorkItem?

    /// True while the user is dragging the resize handle. The terminal keeps
    /// rendering clipped to its host, but the pty size must not follow every
    /// intermediate drag width.
    private(set) var isInteractingWithWidthResize: Bool = false

    var shouldFreezeTerminalResize: Bool {
        isAnimating || isInteractingWithWidthResize
    }

    /// File explorer: false hides the editor pane, leaving only the tree.
    var filesShowsEditor: Bool {
        didSet {
            if !filesShowsEditor { filesShowsTree = true }
            UserDefaults.standard.set(filesShowsEditor, forKey: Self.keyFilesShowsEditor)
        }
    }

    /// File explorer: false hides the tree pane, leaving only the editor.
    var filesShowsTree: Bool {
        didSet {
            if !filesShowsTree { filesShowsEditor = true }
            UserDefaults.standard.set(filesShowsTree, forKey: Self.keyFilesShowsTree)
        }
    }

    /// Changes: false hides the diff pane, leaving only the changes list.
    var gitShowsDiff: Bool {
        didSet { UserDefaults.standard.set(gitShowsDiff, forKey: Self.keyGitShowsDiff) }
    }

    init() {
        let defaults = UserDefaults.standard
        self.isExpanded = defaults.object(forKey: Self.keyExpanded) as? Bool ?? false
        let savedTab = defaults.string(forKey: Self.keyActiveTab) ?? ""
        self.activeTab = InspectorTab(persisted: savedTab) ?? .changes
        let savedWidth = defaults.object(forKey: Self.keyWidth) as? Double
        self.width = Self.clamped(CGFloat(savedWidth ?? Double(Self.defaultWidth)))
        self.filesShowsEditor = defaults.object(forKey: Self.keyFilesShowsEditor) as? Bool ?? true
        self.filesShowsTree = defaults.object(forKey: Self.keyFilesShowsTree) as? Bool ?? true
        self.gitShowsDiff = defaults.object(forKey: Self.keyGitShowsDiff) as? Bool ?? true
        if !filesShowsTree && !filesShowsEditor {
            filesShowsTree = true
        }
    }

    static func clamped(_ width: CGFloat) -> CGFloat {
        min(max(width, widthRange.lowerBound), widthRange.upperBound)
    }

    func startResizeAnimation() {
        animationTimer?.cancel()
        isAnimating = true
        let work = DispatchWorkItem { [weak self] in
            self?.isAnimating = false
        }
        animationTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func beginInteractiveResize() {
        isInteractingWithWidthResize = true
    }

    func endInteractiveResize() {
        isInteractingWithWidthResize = false
    }

    /// True if the active tab's detail panel (editor / diff) is currently visible.
    var showsDetailForActiveTab: Bool {
        switch activeTab {
        case .files: return filesShowsEditor
        case .changes: return gitShowsDiff
        }
    }

    var currentMinWidth: CGFloat {
        showsDetailForActiveTab ? Self.minWidthWithDetail : Self.widthRange.lowerBound
    }

    /// Widest the panel may get beside a main column of `hostWidth`. The list
    /// alone stops at the 560 design maximum; with the editor / diff inside it
    /// may grow to the host cap like the old dock did.
    func maxWidth(hostWidth: CGFloat) -> CGFloat {
        let hostCap = max(0, hostWidth * Self.maxWidthFraction)
        return showsDetailForActiveTab ? hostCap : min(Self.widthRange.upperBound, hostCap)
    }

    /// Width the panel actually occupies. The host cap wins over the floor so
    /// a small window never pushes the card off screen.
    func effectiveWidth(hostWidth: CGFloat) -> CGFloat {
        if isFullscreen { return max(0, hostWidth) }
        return min(max(width, currentMinWidth), maxWidth(hostWidth: hostWidth))
    }

    /// Files / Changes button and ⌘⇧E / ⌘⇧G:
    /// - collapsed → open on that tab
    /// - open on the same tab → collapse
    /// - open on the other tab → switch, stay open
    func toggle(_ tab: InspectorTab) {
        if !isExpanded {
            activeTab = tab
            isExpanded = true
        } else if activeTab == tab {
            isExpanded = false
        } else {
            activeTab = tab
        }
    }

    func expand(tab: InspectorTab) {
        activeTab = tab
        isExpanded = true
    }

    /// No-op when the panel is collapsed (no fullscreen without an open panel).
    func toggleFullscreen() {
        guard isExpanded else { return }
        isFullscreen.toggle()
    }

    func setWidth(_ newWidth: CGFloat, hostWidth: CGFloat) {
        let floor = currentMinWidth
        let ceiling = max(floor, maxWidth(hostWidth: hostWidth))
        width = min(max(floor, newWidth), ceiling)
    }
}
