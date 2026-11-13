import AppKit
import Testing
@testable import openOwl

/// The command registry behind the Terminal / View menus and the ⌘⇧P
/// palette (REQ-011 T6).
@Suite("AppCommand")
@MainActor
struct AppCommandTests {

    private func enabled(_ id: AppCommand.ID, _ state: AppCommandState) -> Bool {
        AppCommand.command(id).isEnabled(state)
    }

    private var terminalFocused: AppCommandState {
        AppCommandState(front: .terminal, terminalFocused: true, hasSpace: true, activeTabPaneCount: 1)
    }

    @Test func everyIDHasExactlyOneCommand() {
        for id in AppCommand.ID.allCases {
            #expect(AppCommand.all.filter { $0.id == id }.count == 1, "\(id)")
        }
        #expect(AppCommand.all.count == AppCommand.ID.allCases.count)
    }

    /// The menus are generated from the registry; these are the items and
    /// key equivalents the hand-built menus had.
    @Test func terminalMenu_keepsItsItemsAndKeys() {
        let menu = AppCommand.all.filter { $0.menu == .terminal }
        #expect(menu.map(\.title) == [
            "New Tab", "Close Tab", "Split Right", "Split Down", "Maximize Pane", "Find...",
            "Focus Left", "Focus Right", "Focus Up", "Focus Down",
        ])
        #expect(menu.map { $0.shortcut?.display } == [
            "⌘T", "⌘W", "⌘D", "⇧⌘D", "⇧⌘↩", "⌘F", "⌘←", "⌘→", "⌘↑", "⌘↓",
        ])
        #expect(menu.map(\.group) == [0, 0, 1, 1, 2, 2, 3, 3, 3, 3])
    }

    @Test func viewMenu_keepsItsItemsAndAddsThePalette() {
        let menu = AppCommand.all.filter { $0.menu == .view }
        #expect(menu.map(\.title) == [
            "Terminal", "Files", "Changes", "Quick Open", "Command Palette…", "Toggle Sidebar",
            "Markdown Preview", "Jump to Agent Needing You",
        ])
        #expect(menu.map { $0.shortcut?.display } == [nil, "⇧⌘E", "⇧⌘G", "⌘P", "⇧⌘P", "⌃⌘S", "⇧⌘V", "⇧⌘J"])
    }

    @Test func menuShortcuts_areUnique() {
        let keys = AppCommand.all.compactMap(\.shortcut).map(\.display)
        #expect(Set(keys).count == keys.count)
    }

    @Test func shortcutMatches_ignoresDeviceBitsAndShiftedCharacters() {
        let palette = AppCommand.command(.commandPalette).shortcut!
        // ⌘⇧P reports "P" as charactersIgnoringModifiers.
        #expect(palette.matches(characters: "P", flags: [.command, .shift]))
        #expect(palette.matches(characters: "p", flags: [.command, .shift, .capsLock]))
        #expect(!palette.matches(characters: "p", flags: [.command]))
        #expect(!palette.matches(characters: "p", flags: [.command, .shift, .option]))
        #expect(!palette.matches(characters: "o", flags: [.command, .shift]))
    }

    // MARK: - Enablement

    @Test func newTab_needsTerminalFocusOrEditorInFront_andASpace() {
        #expect(enabled(.newTab, terminalFocused))
        var state = terminalFocused
        state.hasSpace = false
        #expect(!enabled(.newTab, state))

        state = AppCommandState(front: .terminal, terminalFocused: false, hasSpace: true)
        #expect(!enabled(.newTab, state))

        state.front = .editor
        #expect(enabled(.newTab, state))
    }

    @Test func closeTab_followsWhatIsInFront() {
        #expect(enabled(.closeTab, terminalFocused))
        #expect(!enabled(.closeTab, AppCommandState(front: .terminal, terminalFocused: false)))
        #expect(enabled(.closeTab, AppCommandState(front: .editor, editorHasClosableTab: true)))
        #expect(!enabled(.closeTab, AppCommandState(front: .editor, editorHasClosableTab: false)))
    }

    @Test func splits_needTerminalFocus() {
        for id in [AppCommand.ID.splitRight, .splitDown] {
            #expect(enabled(id, terminalFocused))
            #expect(!enabled(id, AppCommandState(front: .terminal, terminalFocused: false)))
            #expect(!enabled(id, AppCommandState(front: .editor)))
        }
    }

    @Test func findAndMaximize_onlyNeedTheTerminalInFront() {
        for id in [AppCommand.ID.find, .toggleMaximize] {
            #expect(enabled(id, AppCommandState(front: .terminal, terminalFocused: false)))
            #expect(!enabled(id, AppCommandState(front: .editor)))
        }
    }

    @Test func focusMoves_needMoreThanOnePane() {
        var state = terminalFocused
        #expect(!enabled(.focusLeft, state))
        state.activeTabPaneCount = 2
        for id in [AppCommand.ID.focusLeft, .focusRight, .focusUp, .focusDown] {
            #expect(enabled(id, state))
        }
        state.terminalFocused = false
        #expect(!enabled(.focusDown, state))
    }

    @Test func markdownPreview_needsAMarkdownTabInFront() {
        #expect(!enabled(.toggleMarkdownPreview, terminalFocused))
        #expect(!enabled(.toggleMarkdownPreview, AppCommandState(front: .editor)))
        #expect(enabled(.toggleMarkdownPreview, AppCommandState(front: .editor, canToggleMarkdownPreview: true)))
    }

    /// Disabled while nobody waits, so ⇧⌘J reaches the terminal.
    @Test func jumpToAgent_needsAnAgentWaiting() {
        #expect(!enabled(.jumpToAgent, terminalFocused))
        #expect(enabled(.jumpToAgent, AppCommandState(hasAgentNeedingYou: true)))
    }

    @Test func createWorktree_followsState() {
        #expect(!enabled(.createWorktree, AppCommandState()))
        #expect(enabled(.createWorktree, AppCommandState(canCreateWorktree: true)))
    }

    @Test func maximizeTitle_readsRestoreWhileMaximized() {
        let command = AppCommand.command(.toggleMaximize)
        #expect(command.title(in: AppCommandState()) == "Maximize Pane")
        #expect(command.title(in: AppCommandState(isPaneMaximized: true)) == "Restore Pane")
        #expect(command.paletteTitle(in: AppCommandState(isPaneMaximized: true)) == "Restore Pane")
    }
}
