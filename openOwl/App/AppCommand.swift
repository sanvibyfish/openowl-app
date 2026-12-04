import AppKit
import SwiftUI

/// The one definition of an app command (REQ-011 T6). The Terminal and View
/// menus are built from `AppCommand.all`, `validateMenuItem` asks the same
/// `isEnabled`, and the ⌘⇧P palette lists the enabled ones — menus and
/// palette never describe a command twice.
@MainActor
struct AppCommand: Identifiable {
    enum ID: String, CaseIterable {
        case newTab
        case closeTab
        case splitRight
        case splitDown
        case toggleMaximize
        case find
        case focusLeft
        case focusRight
        case focusUp
        case focusDown
        case showTerminal
        case toggleFiles
        case toggleChanges
        case quickOpen
        case commandPalette
        case toggleSidebar
        case toggleMarkdownPreview
        case jumpToAgent
        case createWorktree
        case remoteAccess
        case settings
    }

    enum Menu {
        case terminal
        case view
    }

    struct Shortcut: Equatable {
        /// NSMenuItem key equivalent: a lowercase character or a function key.
        let key: String
        let modifiers: NSEvent.ModifierFlags

        /// Modifiers in menu order (⌃⌥⇧⌘), then the key.
        var display: String {
            var text = ""
            if modifiers.contains(.control) { text += "⌃" }
            if modifiers.contains(.option) { text += "⌥" }
            if modifiers.contains(.shift) { text += "⇧" }
            if modifiers.contains(.command) { text += "⌘" }
            switch key {
            case Self.leftArrow: text += "←"
            case Self.rightArrow: text += "→"
            case Self.upArrow: text += "↑"
            case Self.downArrow: text += "↓"
            case "\r": text += "↩"
            default: text += key.uppercased()
            }
            return text
        }

        /// Device-dependent bits (caps lock, numeric pad) are ignored.
        func matches(characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
            flags.intersection([.command, .shift, .control, .option]) == modifiers
                && characters?.lowercased() == key
        }

        static let leftArrow = String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        static let rightArrow = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        static let upArrow = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        static let downArrow = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
    }

    let id: ID
    /// Menu item title.
    let title: String
    /// Palette row title; menu titles like "Files" need their menu for context.
    let paletteTitle: String
    let systemImage: String
    let shortcut: Shortcut?
    /// nil: palette only.
    let menu: Menu?
    /// Commands of one menu with different groups are separated by a divider.
    let group: Int
    let isEnabled: (AppCommandState) -> Bool
    let perform: (AppCommandContext) -> Void

    init(
        _ id: ID,
        _ title: String,
        palette paletteTitle: String? = nil,
        image systemImage: String,
        shortcut: Shortcut? = nil,
        menu: Menu? = nil,
        group: Int = 0,
        isEnabled: @escaping (AppCommandState) -> Bool = { _ in true },
        perform: @escaping (AppCommandContext) -> Void
    ) {
        self.id = id
        self.title = title
        self.paletteTitle = paletteTitle ?? title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.menu = menu
        self.group = group
        self.isEnabled = isEnabled
        self.perform = perform
    }

    /// Maximize Pane reads "Restore Pane" while a pane is maximized.
    func title(in state: AppCommandState) -> String {
        id == .toggleMaximize && state.isPaneMaximized ? "Restore Pane" : title
    }

    func paletteTitle(in state: AppCommandState) -> String {
        id == .toggleMaximize && state.isPaneMaximized ? "Restore Pane" : paletteTitle
    }

    static func command(_ id: ID) -> AppCommand {
        all.first { $0.id == id }!
    }

    private static func key(_ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> Shortcut {
        Shortcut(key: key, modifiers: modifiers)
    }

    /// Menu order. Enablement rules mirror the terminal shortcuts in
    /// `AppDelegate.handleLocalKeyDown`.
    static let all: [AppCommand] = [
        // Terminal menu
        AppCommand(
            .newTab, "New Tab", palette: "New Terminal Tab", image: "plus",
            shortcut: key("t"), menu: .terminal,
            // Gated on terminal focus like ⌘W / ⌘D so text fields keep ⌘T;
            // with a file tab in front it brings the terminal back with a
            // new tab. A tab needs a Space to belong to.
            isEnabled: { ($0.terminalFocused || $0.front == .editor) && $0.hasSpace },
            perform: { context in
                context.editor.focusTerminal()
                context.workspace.newTab()
            }
        ),
        AppCommand(
            .closeTab, "Close Tab", image: "xmark",
            shortcut: key("w"), menu: .terminal,
            // ⌘W closes whatever is in front of the card: a file tab or the terminal.
            isEnabled: { $0.front == .editor ? $0.editorHasClosableTab : $0.terminalFocused },
            perform: { context in
                if context.editor.front == .editor {
                    context.editor.closeActiveTab()
                } else {
                    context.closeCurrentTerminal()
                }
            }
        ),
        AppCommand(
            .splitRight, "Split Right", image: "rectangle.split.2x1",
            shortcut: key("d"), menu: .terminal, group: 1,
            isEnabled: { $0.terminalFocused },
            perform: { $0.workspace.splitCurrent(axis: .horizontal) }
        ),
        AppCommand(
            .splitDown, "Split Down", image: "rectangle.split.1x2",
            shortcut: key("d", [.command, .shift]), menu: .terminal, group: 1,
            isEnabled: { $0.terminalFocused },
            perform: { $0.workspace.splitCurrent(axis: .vertical) }
        ),
        AppCommand(
            .toggleMaximize, "Maximize Pane", image: "arrow.up.left.and.arrow.down.right",
            shortcut: key("\r", [.command, .shift]), menu: .terminal, group: 2,
            isEnabled: { $0.front == .terminal },
            perform: { $0.workspace.toggleMaximizeCurrentPane() }
        ),
        AppCommand(
            .find, "Find...", palette: "Find in Terminal", image: "magnifyingglass",
            shortcut: key("f"), menu: .terminal, group: 2,
            // Search can start while the cursor is elsewhere in the window
            // (sidebar, status bar), so only the terminal must be in front.
            isEnabled: { $0.front == .terminal },
            perform: { context in
                if let paneID = context.workspace.activeFocusedPaneID {
                    context.workspace.startSearch(paneID: paneID)
                }
            }
        ),
        focus(.focusLeft, "Focus Left", image: "arrow.left", key: Shortcut.leftArrow, direction: .left),
        focus(.focusRight, "Focus Right", image: "arrow.right", key: Shortcut.rightArrow, direction: .right),
        focus(.focusUp, "Focus Up", image: "arrow.up", key: Shortcut.upArrow, direction: .up),
        focus(.focusDown, "Focus Down", image: "arrow.down", key: Shortcut.downArrow, direction: .down),

        // View menu
        AppCommand(
            .showTerminal, "Terminal", palette: "Show Terminal", image: "terminal",
            menu: .view,
            perform: { $0.editor.focusTerminal() }
        ),
        AppCommand(
            .toggleFiles, "Files", palette: "Toggle Files Panel", image: "folder",
            shortcut: key("e", [.command, .shift]), menu: .view,
            perform: { $0.inspector.toggle(.files) }
        ),
        AppCommand(
            .toggleChanges, "Changes", palette: "Toggle Changes Panel", image: "plusminus",
            shortcut: key("g", [.command, .shift]), menu: .view,
            perform: { $0.inspector.toggle(.changes) }
        ),
        AppCommand(
            .quickOpen, "Quick Open", palette: "Quick Open File", image: "doc.text.magnifyingglass",
            shortcut: key("p"), menu: .view, group: 1,
            perform: { _ in NotificationCenter.default.post(name: .quickOpen, object: nil) }
        ),
        AppCommand(
            .commandPalette, "Command Palette…", image: "command",
            shortcut: key("p", [.command, .shift]), menu: .view, group: 1,
            perform: { $0.palette.present() }
        ),
        AppCommand(
            .toggleSidebar, "Toggle Sidebar", image: "sidebar.left",
            shortcut: key("s", [.control, .command]), menu: .view, group: 1,
            // ContentView reads the same key through @AppStorage and animates the change.
            perform: { _ in
                let defaults = UserDefaults.standard
                let isVisible = defaults.object(forKey: SpaceSidebar.visibleKey) as? Bool ?? true
                defaults.set(!isVisible, forKey: SpaceSidebar.visibleKey)
            }
        ),
        AppCommand(
            .toggleMarkdownPreview, "Markdown Preview", palette: "Toggle Markdown Preview", image: "doc.richtext",
            shortcut: key("v", [.command, .shift]), menu: .view, group: 2,
            // Disabled elsewhere so ⇧⌘V still reaches the terminal.
            isEnabled: { $0.canToggleMarkdownPreview },
            perform: { $0.editor.toggleMarkdownPreview() }
        ),
        AppCommand(
            .jumpToAgent, "Jump to Agent Needing You", image: "exclamationmark.bubble",
            shortcut: key("j", [.command, .shift]), menu: .view, group: 3,
            // Disabled otherwise so ⇧⌘J still reaches ghostty's own binding.
            isEnabled: { $0.hasAgentNeedingYou },
            perform: { context in
                if let paneID = context.agents.oldestNeedsYouPaneID {
                    context.activatePane(paneID)
                }
            }
        ),

        // Palette only
        AppCommand(
            .createWorktree, "Create Worktree", image: "arrow.triangle.branch",
            isEnabled: { $0.canCreateWorktree },
            perform: { context in
                guard let root = context.activeWorktreeRoot else { return }
                Task { await createWorktreeReportingFailure(for: root, in: context.projects) }
            }
        ),
        AppCommand(
            .remoteAccess, "Remote Access Settings", image: "iphone",
            isEnabled: { _ in RemoteAccess.isEnabled },
            perform: { context in
                UserDefaults.standard.set(SettingsSection.remoteAccess.rawValue, forKey: SettingsSection.storageKey)
                context.openSettings()
            }
        ),
        AppCommand(
            .settings, "Settings", image: "gearshape",
            // The Settings scene's own key equivalent.
            shortcut: key(","),
            perform: { $0.openSettings() }
        ),
    ]

    /// ⌘ + arrow moves focus between panes. Disabled with one pane: an enabled
    /// menu item would consume ⌘ + arrow before ghostty's own binding sees it.
    private static func focus(
        _ id: ID,
        _ title: String,
        image: String,
        key arrow: String,
        direction: TerminalFocusDirection
    ) -> AppCommand {
        AppCommand(
            id, title, palette: title.replacingOccurrences(of: "Focus", with: "Focus Pane"), image: image,
            shortcut: key(arrow), menu: .terminal, group: 3,
            isEnabled: { $0.terminalFocused && $0.activeTabPaneCount > 1 },
            perform: { $0.workspace.focusNeighbor(direction) }
        )
    }
}

/// What command enablement depends on, read from the stores in one place
/// (`AppCommandContext.state`) so the rules stay pure.
struct AppCommandState: Equatable {
    var front: EditorStore.Front = .terminal
    /// The terminal is in front and owns the keyboard. Terminal shortcuts
    /// (⌘T / ⌘W / ⌘D / ⌘ + arrow) require it, so a focused text field keeps
    /// them: menu key equivalents run before the shortcut ever reaches it.
    var terminalFocused = false
    /// A Space (Home or a project) is active.
    var hasSpace = false
    /// A file or diff tab is selected (⌘W has something to close).
    var editorHasClosableTab = false
    var activeTabPaneCount = 0
    var isPaneMaximized = false
    /// The active project (or a worktree's root) can take a new worktree.
    var canCreateWorktree = false
    /// A Markdown file tab is in front (⇧⌘V switches Source / Preview).
    var canToggleMarkdownPreview = false
    /// An agent pane waits for the user (⇧⌘J jumps to it).
    var hasAgentNeedingYou = false
}

/// The stores a command acts on.
@MainActor
struct AppCommandContext {
    let workspace: TerminalWorkspaceStore
    let editor: EditorStore
    let inspector: InspectorStore
    let projects: ProjectStore
    let palette: CommandPaletteStore
    let agents: AgentStatusStore
    let openSettings: OpenSettingsAction

    /// - Parameter terminalHasKeyboard: a `TerminalNSView` is first
    ///   responder. Menus pass the real answer; the palette passes `true`
    ///   because it hands the keyboard back before a command runs.
    func state(terminalHasKeyboard: Bool) -> AppCommandState {
        let activeTab = workspace.tabs.first { $0.id == workspace.activeTabID }
        let root = activeWorktreeRoot
        return AppCommandState(
            front: editor.front,
            terminalFocused: editor.front == .terminal && terminalHasKeyboard,
            hasSpace: workspace.activeNamespace != nil,
            editorHasClosableTab: editor.activeTabURL != nil || editor.isDiffActive,
            activeTabPaneCount: activeTab?.splitTree.leafCount ?? 0,
            isPaneMaximized: workspace.maximizedPaneID != nil,
            canCreateWorktree: root.map { $0.branchPrefix != nil && !projects.isCreatingWorktree(rootID: $0.id) } ?? false,
            canToggleMarkdownPreview: editor.canToggleMarkdownPreview,
            hasAgentNeedingYou: agents.oldestNeedsYouPaneID != nil
        )
    }

    /// The root project of the active Space: the project itself, or the
    /// project a worktree belongs to. nil in Home.
    var activeWorktreeRoot: ProjectItem? {
        guard let id = projects.activeProjectID,
              let project = projects.projects.first(where: { $0.id == id }) else { return nil }
        guard let rootID = project.worktreeOf else { return project }
        return projects.projects.first { $0.id == rootID }
    }

    /// Bring a pane forward from anywhere: its Space, its tab, the pane
    /// itself, with the terminal in front of the card. The sidebar Agents
    /// rows and ⇧⌘J.
    func activatePane(_ paneID: UUID) {
        guard let location = workspace.location(of: paneID) else { return }
        if workspace.activeNamespace != location.namespace {
            guard projects.activate(location.namespace) else { return }
        }
        editor.focusTerminal()
        workspace.selectPane(paneID, in: location.namespace)
    }

    /// Close Tab with the terminal in front; also the ⌘W key path.
    func closeCurrentTerminal() {
        switch workspace.closeCurrent(approveProjectDeactivation: {
            projects.activate(.freeTerminal(projects.freeTerminalID))
        }) {
        case .none:
            break
        case .closeWindow:
            NSApp.keyWindow?.performClose(nil)
        case .projectEmptied:
            break
        }
    }
}
