import AppKit
import SwiftUI
import UserNotifications

/// Decides whether the app-level Escape/Ctrl-C fallback may bypass AppKit's
/// current responder. This is intentionally separate from pane lookup so the
/// responder-chain policy can be regression tested without a live terminal.
enum TerminalFallbackResponderPolicy {
    /// Ctrl-C / general terminal key fallback: don't steal from text fields,
    /// outlines (copy selection), tables, etc.
    static func allowsFallback(
        from responder: NSResponder?,
        in window: NSWindow?,
        terminalWindow: NSWindow?
    ) -> Bool {
        allowsFallback(
            from: responder,
            in: window,
            terminalWindow: terminalWindow,
            mode: .general
        )
    }

    /// Escape is special: users almost always mean "send ESC to the shell /
    /// cancel in the terminal". Only real text editing should keep it.
    /// File tree / table focus must NOT strand Escape (common intermittent bug).
    static func allowsEscapeFallback(
        from responder: NSResponder?,
        in window: NSWindow?,
        terminalWindow: NSWindow?
    ) -> Bool {
        allowsFallback(
            from: responder,
            in: window,
            terminalWindow: terminalWindow,
            mode: .escape
        )
    }

    private enum Mode { case general, escape }

    private static func allowsFallback(
        from responder: NSResponder?,
        in window: NSWindow?,
        terminalWindow: NSWindow?,
        mode: Mode
    ) -> Bool {
        guard let window,
              window === terminalWindow,
              !(window is NSPanel),
              window.sheetParent == nil,
              window.attachedSheet == nil else {
            return false
        }
        guard let responder else { return true }
        if let terminal = responder as? TerminalNSView {
            // An active terminal receives the original event through AppKit.
            // A stale/hidden terminal may fall back to the workspace's active pane.
            return !terminal.acceptsTerminalKeyboardInput
        }
        if responder === window { return true }

        guard let view = responder as? NSView else {
            // Menus and other non-view responders own their keyboard interaction.
            return false
        }
        if !isAttachedAndVisible(view, in: window) {
            // SwiftUI can leave the old control as first responder briefly after
            // a dock/tab transition. A detached or hidden control no longer owns
            // keyboard interaction and must not strand Escape.
            return true
        }
        switch mode {
        case .escape:
            return !isTextEditingInput(view)
        case .general:
            return !isInteractiveInput(view)
        }
    }

    private static func isAttachedAndVisible(_ view: NSView, in window: NSWindow) -> Bool {
        guard view.window === window else { return false }

        var candidate: NSView? = view
        while let current = candidate {
            if current.isHidden || current.alphaValue < 0.01 {
                return false
            }
            candidate = current.superview
        }
        return true
    }

    /// True text editing only — Escape should stay with these (rename, commit,
    /// Quick Open, terminal search field).
    private static func isTextEditingInput(_ view: NSView) -> Bool {
        var candidate: NSView? = view
        while let current = candidate {
            if current is NSTextView || current is NSTextField {
                return true
            }
            candidate = current.superview
        }
        return false
    }

    private static func isInteractiveInput(_ view: NSView) -> Bool {
        var candidate: NSView? = view
        while let current = candidate {
            // NSTextView covers the shared field editor used by NSTextField.
            // Outline/table/collection keep Ctrl-C for copy; Escape uses the
            // narrower isTextEditingInput check instead.
            if current is NSTextView
                || current is NSTextField
                || current is NSOutlineView
                || current is NSTableView
                || current is NSCollectionView {
                return true
            }
            candidate = current.superview
        }
        return false
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    weak var ghosttyManager: GhosttyAppManager?
    var workspaceStore: TerminalWorkspaceStore?
    weak var projectStore: ProjectStore?
    weak var inspectorStore: InspectorStore?
    weak var fileExplorerStore: FileExplorerStore?
    weak var editorStore: EditorStore?
    weak var commandPalette: CommandPaletteStore?
    weak var agentStatusStore: AgentStatusStore?
    /// SwiftUI's Settings opener, for the palette-only Settings commands.
    var openSettings: OpenSettingsAction?
    private var localKeyMonitor: Any?
    let resourceMonitor = ResourceMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        GitExecutable.logChoice()
        OpenOwlScriptRuntime.appDelegate = self
        NSApp.setActivationPolicy(.regular)
        UNUserNotificationCenter.current().delegate = self
        applyDevIcon()
        ensureEditMenu()
        installTerminalMenu()
        installViewMenu()
        installLocalKeyMonitor()
        // The worktree/pane session list is gone (REQ-011 T2); drop its key.
        UserDefaults.standard.removeObject(forKey: "openowl.ui.sessionListVisible")
        // The Files panel lost its editor column (REQ-011 T4); drop its toggles.
        UserDefaults.standard.removeObject(forKey: "openowl.rightDock.files.showsEditor")
        UserDefaults.standard.removeObject(forKey: "openowl.rightDock.files.showsTree")
        // Diffs open as tabs in the main card (REQ-011 T5); drop the Changes diff toggle.
        UserDefaults.standard.removeObject(forKey: "openowl.rightDock.git.showsDiff")
        #if DEBUG
        installDebugMenu()
        #endif
        requestNotificationPermission()
        startResourceMonitor()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // SwiftUI rebuilds its menus when the scene changes; re-assert our View
        // entries if that dropped them. Idempotent — no-ops when already there.
        installViewMenu()
    }

    /// Sampling is independent of notification permission — keep the two apart
    /// so the monitor does not wait on (or get skipped by) the auth callback.
    private func startResourceMonitor() {
        resourceMonitor.onSelfProcessAlert = { [weak self] _ in
            guard let self else { return }
            if let dump = self.ghosttyManager?.diagnosticDump() {
                AppLogger.log("resource-monitor", "openOwl self-alert dump:\n%@", dump)
            }
            if let workspace = self.workspaceStore {
                AppLogger.log(
                    "resource-monitor",
                    "workspace tabs=%d visible=%d namespace=%@",
                    workspace.tabs.count,
                    workspace.visibleTabs.count,
                    String(describing: workspace.activeNamespace)
                )
            }
        }
        resourceMonitor.start()
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error {
                AppLogger.log("notification", "authorization failed: %@", error.localizedDescription)
                return
            }
            guard granted else {
                // Resource alerts are delivered as user notifications, so a
                // denial silences the whole alerting path. Say so explicitly —
                // "no alerts" must not read as "nothing is wrong".
                AppLogger.log(
                    "notification",
                    "permission denied — resource alerts cannot be delivered"
                )
                return
            }
            AppLogger.log("notification", "permission granted")
        }
    }

    /// In Debug builds, override the Dock icon with the DEV-badged variant.
    /// The asset catalog compiler generates an incomplete icns for alternate icon sets,
    /// so we load the full-resolution image from Assets.car at runtime instead.
    private func applyDevIcon() {
        #if DEBUG
        if let devIcon = NSImage(named: "AppIconDev") {
            NSApp.applicationIconImage = devIcon
        }
        #endif
    }

    /// SwiftUI sometimes omits the Edit menu. Ensure Cut/Copy/Paste/Select All exist
    /// so that TextField and TextEditor support Cmd+C/V/X/A.
    private func ensureEditMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }

        // Check if Edit menu already exists
        if mainMenu.item(withTitle: "Edit") != nil { return }

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editMenuItem.submenu = editMenu

        // Insert after the app menu (index 1)
        let insertIndex = min(1, mainMenu.items.count)
        mainMenu.insertItem(editMenuItem, at: insertIndex)
    }

    // MARK: - Terminal Menu

    private func installTerminalMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }

        let menu = NSMenu(title: "Terminal")
        menuItems(for: .terminal).forEach(menu.addItem)

        let menuItem = NSMenuItem(title: "Terminal", action: nil, keyEquivalent: "")
        menuItem.submenu = menu
        let insertIndex = min(mainMenu.items.count, 3) // After Edit
        mainMenu.insertItem(menuItem, at: insertIndex)
    }

    // MARK: - View Menu

    private func installViewMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }

        let items = menuItems(for: .view)

        // SwiftUI's WindowGroup already contributes a "View" menu (full screen,
        // toolbar). Adding a second NSMenu titled "View" put two "View"s in the
        // menu bar, so reuse the existing one and put our entries above
        // SwiftUI's own. Idempotent: called again from applicationDidBecomeActive
        // in case SwiftUI rebuilt its menu since launch.
        if let viewMenu = mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "View" }) {
            guard viewMenu.item(withTitle: AppCommand.command(.quickOpen).title) == nil else { return }
            // Inserted back-to-front so the group lands in reading order at the top.
            for item in (items + [.separator()]).reversed() {
                viewMenu.insertItem(item, at: 0)
            }
            return
        }

        // No SwiftUI View menu (unexpected, but don't lose the commands).
        let menu = NSMenu(title: "View")
        items.forEach(menu.addItem)

        let menuItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        menuItem.submenu = menu
        mainMenu.insertItem(menuItem, at: min(mainMenu.items.count, 4))
    }

    /// One `AppCommand` per item, a separator between groups. The item
    /// carries its command id; `validateMenuItem` and `menuPerformCommand`
    /// look the command up by it.
    private func menuItems(for menu: AppCommand.Menu) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        var group: Int?
        for command in AppCommand.all where command.menu == menu {
            if let group, group != command.group {
                items.append(.separator())
            }
            group = command.group
            let item = NSMenuItem(
                title: command.title,
                action: #selector(menuPerformCommand(_:)),
                keyEquivalent: command.shortcut?.key ?? ""
            )
            if let shortcut = command.shortcut {
                item.keyEquivalentModifierMask = shortcut.modifiers
            }
            item.representedObject = command.id.rawValue
            items.append(item)
        }
        return items
    }


    // MARK: - Debug Menu

    #if DEBUG
    private func installDebugMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let menu = NSMenu(title: "Debug")

        let diag = NSMenuItem(title: "Copy Diagnostic to Clipboard", action: #selector(menuCopyDiagnostic), keyEquivalent: "i")
        diag.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(diag)

        let menuItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        menuItem.submenu = menu
        mainMenu.addItem(menuItem)
    }

    @objc private func menuCopyDiagnostic() {
        guard let dump = ghosttyManager?.diagnosticDump() else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(dump, forType: .string)
        NSLog("openOwl: [Debug] Diagnostic copied to clipboard (%d bytes)", dump.count)
    }
    #endif

    // MARK: - Commands

    /// nil until openOwlApp has handed over the stores.
    private var commandContext: AppCommandContext? {
        guard let workspaceStore, let editorStore, let inspectorStore, let projectStore,
              let commandPalette, let agentStatusStore, let openSettings else { return nil }
        return AppCommandContext(
            workspace: workspaceStore,
            editor: editorStore,
            inspector: inspectorStore,
            projects: projectStore,
            palette: commandPalette,
            agents: agentStatusStore,
            openSettings: openSettings
        )
    }

    private func command(for menuItem: NSMenuItem) -> AppCommand? {
        guard let raw = menuItem.representedObject as? String,
              let id = AppCommand.ID(rawValue: raw) else { return nil }
        return AppCommand.command(id)
    }

    @objc private func menuPerformCommand(_ sender: NSMenuItem) {
        guard let command = command(for: sender), let context = commandContext else { return }
        command.perform(context)
    }

    // MARK: - Menu Validation
    // NSMenuItemValidation is implicitly conformed via NSObject

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = command(for: menuItem) else { return true }
        guard let context = commandContext else { return false }
        // Menu key-equivalents run before NSEvent local monitors, so the
        // focus rule must match handleLocalKeyDown: shortcuts don't fire
        // when the search TextField (or any other non-terminal control) has focus.
        let state = context.state(terminalHasKeyboard: NSApp.keyWindow?.firstResponder is TerminalNSView)
        menuItem.title = command.title(in: state)
        return command.isEnabled(state)
    }


    deinit {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSLog("openOwl: applicationWillTerminate")
        resourceMonitor.stop()
        // Stop all security-scoped access sessions so macOS can clean up
        projectStore?.bookmarkStore.stopAll()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let hasActiveTerminal = ghosttyManager?.needsConfirmQuit() ?? false
        // The editor keeps unsaved buffers in EditorStore and only writes them
        // on context change / window disappear, which macOS does not run on quit.
        // Without this check ⌘Q dropped them with no prompt and no log.
        let unsaved = fileExplorerStore?.unsavedTabNames ?? []

        AppLogger.log(
            "app-lifecycle",
            "terminate requested terminal=%d unsaved=%d",
            hasActiveTerminal ? 1 : 0,
            unsaved.count
        )

        guard hasActiveTerminal || !unsaved.isEmpty else {
            return .terminateNow
        }

        var reasons: [String] = []
        if !unsaved.isEmpty {
            reasons.append("These files have unsaved changes:\n" + unsaved.map { "• \($0)" }.joined(separator: "\n"))
        }
        if hasActiveTerminal {
            reasons.append("A terminal command is still running. Quitting will stop it.")
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Quit openOwl?"
        alert.informativeText = reasons.joined(separator: "\n\n")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: unsaved.isEmpty ? "Quit" : "Discard and Quit")

        let confirmed = alert.runModal() == .alertSecondButtonReturn
        AppLogger.log("app-lifecycle", "terminate %@", confirmed ? "confirmed" : "cancelled")
        return confirmed ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func installLocalKeyMonitor() {
        // Pane-drag cleanup used to hang off .leftMouseUp here, but AppKit's
        // dragging session never routes that event through NSApp.sendEvent, so
        // the monitor never fired. TerminalWorkspaceView polls the button state
        // instead — see watchForPaneDragEnd.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                // Clicking a pane in a background window: see TerminalFocusPolicy.paneToFocus.
                if let window = event.window,
                   let pane = TerminalFocusPolicy.paneToFocus(
                       TerminalNSView.self, forClickAt: event.locationInWindow, in: window
                   ) {
                    window.makeFirstResponder(pane)
                }
                return event
            }
            return self.handleLocalKeyDown(event) ? nil : event
        }
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> Bool {
        guard let workspaceStore else { return false }

        // The command palette, then Quick Open, owns Escape while it is up.
        // The responder policy below otherwise hands Escape to the shell
        // whenever a result row (a non-text view) has focus, clearing the
        // terminal's input line.
        if event.keyCode == 53,
           event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty {
            if let commandPalette, commandPalette.isPresented {
                commandPalette.dismiss()
                return true
            }
            if fileExplorerStore?.isQuickOpenPresented == true {
                fileExplorerStore?.dismissQuickOpen()
                return true
            }
        }

        // ⌘⇧P opens the palette from anywhere — terminal, editor or a text
        // field — without depending on the View menu item SwiftUI may rebuild.
        let paletteCommand = AppCommand.command(.commandPalette)
        if paletteCommand.shortcut?.matches(characters: event.charactersIgnoringModifiers, flags: event.modifierFlags) == true,
           let context = commandContext {
            paletteCommand.perform(context)
            return true
        }

        // Search shortcuts: Esc (close) works from anywhere while the terminal is in front.
        // Return/Shift+Return (navigate) only when the search text field is focused —
        // if TerminalNSView has focus, the user is typing in the terminal and Return
        // must reach the shell (e.g. IME confirmation, command execution).
        if let paneID = workspaceStore.searchPaneClosedByEscape(
            terminalInFront: editorStore?.front != .editor
        ) {
            switch event.keyCode {
            // Return/Shift+Return handled by SwiftUI onKeyPress in TerminalSearchOverlay —
            // only fires when the search text field has SwiftUI focus, so it never
            // steals Enter from the terminal (IME confirmation, command execution).
            case 53: // Escape — close search from anywhere
                AppLogger.log(
                    "keyboard-routing",
                    "escape consumed=terminal-search pane=%@",
                    paneID.uuidString.prefix(8) as CVarArg
                )
                workspaceStore.endSearch(paneID: paneID)
                ghosttyManager?.terminalView(for: paneID)?.performBindingAction("end_search")
                _ = ghosttyManager?.focusPane(paneID)
                return true
            default:
                break
            }
        }

        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if routeTerminalFallbackKeyDown(event, flags: flags) {
            return true
        }

        if let shortcut = NumberShortcut(characters: event.charactersIgnoringModifiers, flags: flags) {
            handleNumberShortcut(shortcut, workspaceStore: workspaceStore)
            return true
        }

        guard flags.contains(.command) else { return false }
        guard !flags.contains(.control), !flags.contains(.option) else { return false }

        // With a file tab in front of the card only ⌘W is handled here: it
        // closes that tab (as the Terminal menu's Close Tab does). Everything
        // below is a terminal shortcut.
        if let editorStore, editorStore.front == .editor {
            guard flags == [.command],
                  event.charactersIgnoringModifiers?.lowercased() == "w",
                  editorStore.activeTabURL != nil || editorStore.isDiffActive else { return false }
            editorStore.closeActiveTab()
            return true
        }

        // Cmd+Shift+Return: toggle maximize/restore current pane (terminal tab only)
        if flags == [.command, .shift], event.keyCode == 36 {
            workspaceStore.toggleMaximizeCurrentPane()
            return true
        }

        // If focus is not on a TerminalNSView (e.g. search field, commit message),
        // pass all events through so standard text-editing shortcuts work.
        guard NSApp.keyWindow?.firstResponder is TerminalNSView else { return false }

        // Arrow key pane navigation: only intercept when multiple panes exist.
        // Single-pane: let ghostty handle its own Cmd+arrow bindings.
        let isMultiPane: Bool = {
            guard let tab = workspaceStore.tabs.first(where: { $0.id == workspaceStore.activeTabID }) else { return false }
            return tab.splitTree.leafCount > 1
        }()

        if isMultiPane {
            switch event.keyCode {
            case 123: // Left arrow
                if flags.contains(.shift) {
                    workspaceStore.swapPaneWithNeighbor(.left)
                } else {
                    workspaceStore.focusNeighbor(.left)
                }
                return true
            case 124: // Right arrow
                if flags.contains(.shift) {
                    workspaceStore.swapPaneWithNeighbor(.right)
                } else {
                    workspaceStore.focusNeighbor(.right)
                }
                return true
            case 125: // Down arrow
                if flags.contains(.shift) {
                    workspaceStore.swapPaneWithNeighbor(.down)
                } else {
                    workspaceStore.focusNeighbor(.down)
                }
                return true
            case 126: // Up arrow
                if flags.contains(.shift) {
                    workspaceStore.swapPaneWithNeighbor(.up)
                } else {
                    workspaceStore.focusNeighbor(.up)
                }
                return true
            default:
                break
            }
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }

        switch chars {
        case "t":
            // Same rule as AppCommand.newTab: this monitor is a second entry
            // point for ⌘T, so graying out the menu item alone would not stop
            // it. A tab needs a Space to belong to.
            guard workspaceStore.activeNamespace != nil else { return false }
            workspaceStore.newTab()
            return true
        case "w":
            commandContext?.closeCurrentTerminal()
            return true
        case "d":
            if flags.contains(.shift) {
                workspaceStore.splitCurrent(axis: .vertical)
            } else {
                workspaceStore.splitCurrent(axis: .horizontal)
            }
            return true
        case "f":
            guard !flags.contains(.shift) else { return false }
            if let paneID = workspaceStore.activeFocusedPaneID {
                workspaceStore.startSearch(paneID: paneID)
            }
            return true
        default:
            return false
        }
    }

    /// Out-of-range numbers are swallowed too, so they never reach the shell.
    private func handleNumberShortcut(_ shortcut: NumberShortcut, workspaceStore: TerminalWorkspaceStore) {
        switch shortcut {
        case .tab(let index):
            let tabs = workspaceStore.visibleTabs
            guard tabs.indices.contains(index) else { return }
            editorStore?.focusTerminal()
            workspaceStore.selectTab(id: tabs[index].id)
        case .space(let index):
            guard let projectStore else { return }
            let rows = SpaceSidebarModel.current(projects: projectStore, workspace: workspaceStore).numberedSpaces
            guard rows.indices.contains(index) else { return }
            // Switching Spaces should also surface the terminal.
            editorStore?.focusTerminal()
            projectStore.activate(rows[index].namespace)
        }
    }

    private func routeTerminalFallbackKeyDown(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        let isEscape = event.keyCode == 53 && (flags.isEmpty || flags == [.shift])
        let isControlC = flags == [.control] && event.charactersIgnoringModifiers?.lowercased() == "c"
        guard isEscape || isControlC else { return false }

        let keyName = isEscape ? "escape" : "ctrl-c"
        // Always log ESC/Ctrl-C attempts so intermittent routing is diagnosable.
        AppLogger.log(
            "keyboard-routing",
            "key=%@ firstResponder=%@",
            keyName,
            NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        )
        guard editorStore?.front != .editor else {
            AppLogger.log(
                "keyboard-routing",
                "fallback blocked key=%@ reason=editor-in-front",
                keyName
            )
            return false
        }

        guard let window = NSApp.keyWindow else { return false }
        let originalResponder = window.firstResponder
        if isEscape,
           let terminalResponder = originalResponder as? TerminalNSView,
           terminalResponder.acceptsTerminalKeyboardInput {
            return terminalResponder.performKeyEquivalent(with: event)
        }

        guard let workspaceStore else { return false }
        guard let paneID = workspaceStore.activeFocusedPaneID else {
            AppLogger.log(
                "keyboard-routing",
                "fallback failed key=%@ reason=no-focused-pane responder=%@",
                keyName,
                originalResponder.map { String(describing: type(of: $0)) } ?? "nil"
            )
            return false
        }
        guard let terminalView = ghosttyManager?.terminalView(for: paneID) else {
            AppLogger.log(
                "keyboard-routing",
                "fallback failed key=%@ reason=no-terminal-view pane=%@ responder=%@",
                keyName,
                paneID.uuidString.prefix(8) as CVarArg,
                originalResponder.map { String(describing: type(of: $0)) } ?? "nil"
            )
            return false
        }

        let allowed = isEscape
            ? TerminalFallbackResponderPolicy.allowsEscapeFallback(
                from: originalResponder,
                in: window,
                terminalWindow: terminalView.window
            )
            : TerminalFallbackResponderPolicy.allowsFallback(
                from: originalResponder,
                in: window,
                terminalWindow: terminalView.window
            )
        guard allowed else {
            if !(originalResponder is TerminalNSView) {
                AppLogger.log(
                    "keyboard-routing",
                    "fallback blocked key=%@ responder=%@",
                    keyName,
                    originalResponder.map { String(describing: type(of: $0)) } ?? "nil"
                )
            }
            return false
        }

        ghosttyManager?.ensurePaneFocused(paneID)
        let handled = terminalView.handleMonitoredKeyDown(event)
        AppLogger.log(
            "keyboard-routing",
            "fallback key=%@ pane=%@ responder=%@ handled=%d terminalAccepts=%d",
            keyName,
            paneID.uuidString.prefix(8) as CVarArg,
            originalResponder.map { String(describing: type(of: $0)) } ?? "nil",
            handled ? 1 : 0,
            terminalView.acceptsTerminalKeyboardInput ? 1 : 0
        )
        return handled
    }
}

// MARK: - Number Shortcuts

/// ⌘1–9 selects a tab of the current Space; ⌃1–9 activates a Space in
/// sidebar order, Home first (REQ-011). Indexes are zero-based.
enum NumberShortcut: Equatable {
    case tab(Int)
    case space(Int)

    init?(characters: String?, flags: NSEvent.ModifierFlags) {
        guard let characters, let number = Int(characters), (1...9).contains(number) else { return nil }
        switch flags.intersection([.command, .shift, .control, .option]) {
        case [.command]: self = .tab(number - 1)
        case [.control]: self = .space(number - 1)
        default: return nil
        }
    }
}

// MARK: - Keyboard Routing

extension AppDelegate {
    /// Route key events to the focused terminal NSView, bypassing SwiftUI's event handling.
    /// Without this, SwiftUI intercepts keys like arrow keys, Tab, Escape, etc.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows {
                window.makeKeyAndOrderFront(self)
            }
        }
        return true
    }
}

// MARK: - User Notifications

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
