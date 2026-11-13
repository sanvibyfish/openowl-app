import AppKit
import Observation

/// One row of the ⌘⇧P palette: a Space to activate or an `AppCommand` to run.
struct CommandPaletteItem: Identifiable, Equatable {
    enum Source: Equatable {
        case space(SpaceRow)
        case command(AppCommand.ID)
    }

    enum ID: Hashable {
        case space(TerminalNamespace)
        case command(AppCommand.ID)
    }

    let source: Source
    let title: String
    let hint: String?
    let shortcut: String?
    /// Character indices of `title` the query matched.
    var matchedIndices: [Int] = []

    var id: ID {
        switch source {
        case .space(let row): .space(row.namespace)
        case .command(let id): .command(id)
        }
    }
}

struct CommandPaletteSection: Equatable {
    enum Kind: Equatable {
        case spaces
        case commands

        var title: String {
            switch self {
            case .spaces: "Spaces"
            case .commands: "Commands"
            }
        }
    }

    let kind: Kind
    let items: [CommandPaletteItem]
}

/// ⌘⇧P command palette (REQ-011 T6): presentation, query and the selected
/// row. Remembers who had the keyboard so closing hands it back.
@MainActor
@Observable
final class CommandPaletteStore {
    /// ">" lists commands only, "#" Spaces only.
    enum Scope: Equatable {
        case all
        case commands
        case spaces
    }

    private(set) var isPresented = false
    var query = "" {
        didSet {
            if query != oldValue { selection = 0 }
        }
    }
    /// Index into the flattened rows of `sections`.
    var selection = 0

    @ObservationIgnored private weak var returnWindow: NSWindow?
    @ObservationIgnored private weak var returnResponder: NSResponder?

    func present() {
        guard !isPresented else { return }
        let window = NSApp.keyWindow
        returnWindow = window
        returnResponder = Self.owner(of: window?.firstResponder)
        query = ""
        selection = 0
        isPresented = true
    }

    /// Closes the palette and gives the keyboard back to the terminal or
    /// editor that had it.
    func dismiss() {
        guard isPresented else { return }
        isPresented = false
        if let returnWindow, let returnResponder {
            returnWindow.makeFirstResponder(returnResponder)
        }
        returnWindow = nil
        returnResponder = nil
    }

    func moveSelection(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        selection = ((selection + delta) % count + count) % count
    }

    /// A text field edits through the window's shared field editor, which the
    /// palette's own field reuses; remember the field, not the editor.
    private static func owner(of responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSResponder {
            return field
        }
        return responder
    }

    // MARK: - Matching

    static func parse(_ query: String) -> (scope: Scope, text: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix(">") {
            return (.commands, String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        if trimmed.hasPrefix("#") {
            return (.spaces, String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        return (.all, trimmed)
    }

    /// Fuzzy-filters both groups with Quick Open's matcher. With no text the
    /// rows keep their order (sidebar order, menu order) and Spaces come
    /// first; with text each group is sorted by score and the group holding
    /// the best match comes first, so ↵ runs the best match.
    static func sections(
        query: String,
        spaces: [CommandPaletteItem],
        commands: [CommandPaletteItem]
    ) -> [CommandPaletteSection] {
        let (scope, text) = parse(query)
        var scored: [(section: CommandPaletteSection, best: Int)] = []
        if scope != .commands {
            scored.append(filter(spaces, kind: .spaces, text: text))
        }
        if scope != .spaces {
            scored.append(filter(commands, kind: .commands, text: text))
        }
        let nonEmpty = scored.filter { !$0.section.items.isEmpty }
        guard !text.isEmpty else { return nonEmpty.map(\.section) }
        return nonEmpty
            .enumerated()
            .sorted { lhs, rhs in
                lhs.element.best != rhs.element.best
                    ? lhs.element.best > rhs.element.best
                    : lhs.offset < rhs.offset
            }
            .map(\.element.section)
    }

    private static func filter(
        _ items: [CommandPaletteItem],
        kind: CommandPaletteSection.Kind,
        text: String
    ) -> (section: CommandPaletteSection, best: Int) {
        guard !text.isEmpty else {
            return (CommandPaletteSection(kind: kind, items: items), 0)
        }
        let query = text.lowercased()
        let matches = items.enumerated().compactMap { offset, item -> (item: CommandPaletteItem, score: Int, offset: Int)? in
            guard let match = FileExplorerStore.fuzzyMatch(name: item.title, path: item.title, query: query) else {
                return nil
            }
            var matched = item
            matched.matchedIndices = match.indices
            return (matched, match.score, offset)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
        return (CommandPaletteSection(kind: kind, items: matches.map(\.item)), matches.first?.score ?? 0)
    }

    // MARK: - Rows

    /// Every Space, including the ones the sidebar hides; a Space shows its
    /// ⌃1–9 shortcut when the sidebar numbers it among the first nine.
    static func spaceItems(_ rows: [SpaceRow], numbered: [SpaceRow]) -> [CommandPaletteItem] {
        rows.map { row in
            let index = numbered.firstIndex { $0.namespace == row.namespace }
            return CommandPaletteItem(
                source: .space(row),
                title: row.title,
                hint: row.meta,
                shortcut: index.flatMap { $0 < 9 ? "⌃\($0 + 1)" : nil }
            )
        }
    }

    /// Enabled commands in menu order, without the palette's own entry.
    static func commandItems(_ commands: [AppCommand], state: AppCommandState) -> [CommandPaletteItem] {
        commands
            .filter { $0.id != .commandPalette && $0.isEnabled(state) }
            .map { command in
                CommandPaletteItem(
                    source: .command(command.id),
                    title: command.paletteTitle(in: state),
                    hint: nil,
                    shortcut: command.shortcut?.display
                )
            }
    }
}
