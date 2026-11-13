import Foundation
import Testing
@testable import openOwl

/// ⌘⇧P palette rows: prefixes, fuzzy matching and ordering (REQ-011 T6).
@Suite("Command palette")
@MainActor
struct CommandPaletteTests {

    private let homeID = UUID()

    private var spaces: [CommandPaletteItem] {
        var app = ProjectItem(path: "/Users/dev/app", name: "app", id: "app")
        app.lastBranch = "main"
        let site = ProjectItem(path: "/Users/dev/site", name: "site", id: "site")
        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: [app, site])
        return CommandPaletteStore.spaceItems(rows, numbered: rows)
    }

    private func commands(_ state: AppCommandState = AppCommandState(
        front: .terminal, terminalFocused: true, hasSpace: true, activeTabPaneCount: 2
    )) -> [CommandPaletteItem] {
        CommandPaletteStore.commandItems(AppCommand.all, state: state)
    }

    private func titles(_ query: String) -> [[String]] {
        CommandPaletteStore.sections(query: query, spaces: spaces, commands: commands())
            .map { $0.items.map(\.title) }
    }

    @Test func parse_readsPrefixesAndTrims() {
        #expect(CommandPaletteStore.parse(">split") == (.commands, "split"))
        #expect(CommandPaletteStore.parse("  # site ") == (.spaces, "site"))
        #expect(CommandPaletteStore.parse(" split right ") == (.all, "split right"))
        #expect(CommandPaletteStore.parse("") == (.all, ""))
    }

    @Test func emptyQuery_listsSpacesThenCommandsInOrder() {
        let sections = CommandPaletteStore.sections(query: "", spaces: spaces, commands: commands())
        #expect(sections.map(\.kind) == [.spaces, .commands])
        #expect(sections[0].items.map(\.title) == ["Home", "app", "site"])
        #expect(sections[1].items.first?.title == "New Terminal Tab")
        #expect(sections[1].items.map(\.title) == commands().map(\.title))
    }

    @Test func prefixes_restrictTheGroup() {
        let commandOnly = CommandPaletteStore.sections(query: ">", spaces: spaces, commands: commands())
        #expect(commandOnly.map(\.kind) == [.commands])

        let spaceOnly = CommandPaletteStore.sections(query: "#", spaces: spaces, commands: commands())
        #expect(spaceOnly.map(\.kind) == [.spaces])

        // "s" fuzzy-matches "site" and many commands; "#" keeps only Spaces.
        #expect(titles("#s") == [["site"]])
        #expect(CommandPaletteStore.sections(query: ">site", spaces: spaces, commands: commands()).isEmpty)
    }

    @Test func split_putsSplitCommandsFirst() {
        let sections = CommandPaletteStore.sections(query: "split", spaces: spaces, commands: commands())
        #expect(sections.map(\.kind) == [.commands])
        #expect(sections[0].items.map(\.title) == ["Split Right", "Split Down"])
        #expect(sections[0].items[0].matchedIndices == [0, 1, 2, 3, 4])
    }

    @Test func bestMatchingGroupComesFirst() {
        // "Home" matches exactly; "Show Terminal" etc. only fuzzily.
        let sections = CommandPaletteStore.sections(query: "home", spaces: spaces, commands: commands())
        #expect(sections.first?.kind == .spaces)
        #expect(sections.first?.items.first?.title == "Home")
    }

    @Test func equalScores_keepMenuOrder() {
        let focus = titles(">focus pane")
        #expect(focus == [["Focus Pane Left", "Focus Pane Right", "Focus Pane Up", "Focus Pane Down"]])
    }

    @Test func spaceItems_showControlDigitsForTheFirstNine() {
        let projects = (1...10).map { ProjectItem(path: "/p/\($0)", name: "p\($0)", id: "p\($0)") }
        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: projects)
        let items = CommandPaletteStore.spaceItems(rows, numbered: rows)
        #expect(items.prefix(3).map(\.shortcut) == ["⌃1", "⌃2", "⌃3"])
        #expect(items[8].shortcut == "⌃9")
        #expect(items[9].shortcut == nil)
        #expect(spaces[1].hint == "main")
    }

    @Test func spaceItems_listSpacesTheSidebarHides_withTheSidebarsNumbers() {
        let projects = (1...3).map { ProjectItem(path: "/p/\($0)", name: "p\($0)", id: "p\($0)") }
        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: projects)
        // The sidebar shows Home and p3 only.
        let items = CommandPaletteStore.spaceItems(rows, numbered: [rows[0], rows[3]])
        #expect(items.map(\.title) == ["Home", "p1", "p2", "p3"])
        #expect(items.map(\.shortcut) == ["⌃1", nil, nil, "⌃2"])
    }

    @Test func commandItems_skipDisabledCommandsAndThePaletteItself() {
        let editorInFront = AppCommandState(front: .editor, hasSpace: true, editorHasClosableTab: true)
        let ids = CommandPaletteStore.commandItems(AppCommand.all, state: editorInFront).map(\.id)
        #expect(!ids.contains(.command(.commandPalette)))
        #expect(!ids.contains(.command(.splitRight)))
        #expect(!ids.contains(.command(.createWorktree)))
        #expect(ids.contains(.command(.closeTab)))
        #expect(ids.contains(.command(.newTab)))
        #expect(ids.contains(.command(.settings)))
    }

    @Test func moveSelection_wrapsAndQueryResetsIt() {
        let store = CommandPaletteStore()
        store.moveSelection(-1, count: 3)
        #expect(store.selection == 2)
        store.moveSelection(1, count: 3)
        #expect(store.selection == 0)
        store.moveSelection(1, count: 0)
        #expect(store.selection == 0)

        store.selection = 2
        store.query = "s"
        #expect(store.selection == 0)
    }
}
