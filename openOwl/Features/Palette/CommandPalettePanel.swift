import SwiftUI

/// ⌘⇧P command palette (REQ-011 T6), written like `QuickOpenPanel`: the
/// AppKit-backed `QuickOpenField` takes the keyboard from the terminal and
/// routes ↑ / ↓ / ↵ / Esc. Rows are Spaces (activate) and the enabled
/// `AppCommand`s (run).
struct CommandPalettePanel: View {
    @Environment(CommandPaletteStore.self) private var palette
    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(EditorStore.self) private var editor
    @Environment(InspectorStore.self) private var inspector
    @Environment(ProjectStore.self) private var projects
    @Environment(AgentStatusStore.self) private var agents
    @Environment(\.openSettings) private var openSettings

    private static let width: CGFloat = 620

    private var context: AppCommandContext {
        AppCommandContext(
            workspace: workspace,
            editor: editor,
            inspector: inspector,
            projects: projects,
            palette: palette,
            agents: agents,
            openSettings: openSettings
        )
    }

    private var sections: [CommandPaletteSection] {
        let spaces = SpaceRow.rows(homeID: projects.freeTerminalID, orderedProjects: projects.orderedProjectTabs)
        return CommandPaletteStore.sections(
            query: palette.query,
            spaces: CommandPaletteStore.spaceItems(
                spaces,
                numbered: SpaceSidebarModel.current(projects: projects, workspace: workspace).numberedSpaces
            ),
            commands: CommandPaletteStore.commandItems(
                AppCommand.all,
                state: context.state(terminalHasKeyboard: true)
            )
        )
    }

    var body: some View {
        @Bindable var palette = palette
        let sections = sections
        let rows = sections.flatMap(\.items)
        let selected = rows.isEmpty ? nil : rows[min(palette.selection, rows.count - 1)].id

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppPalette.textMuted)
                QuickOpenField(
                    text: $palette.query,
                    placeholder: "Run a command or jump to a space…",
                    fontSize: 15,
                    onSubmit: {
                        if let item = rows.first(where: { $0.id == selected }) { run(item) }
                    },
                    onMoveSelection: { palette.moveSelection($0, count: rows.count) },
                    onEscape: { palette.dismiss() }
                )
                .frame(maxWidth: .infinity)
                KeyHint(keys: "esc", label: nil)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)

            divider

            if rows.isEmpty {
                Text("No matching commands or spaces")
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sections, id: \.kind) { section in
                                Text(section.kind.title)
                                    .font(AppFonts.sectionHeader)
                                    .foregroundStyle(AppPalette.textMuted)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 8)
                                    .padding(.bottom, 4)
                                ForEach(section.items) { item in
                                    CommandPaletteRow(item: item, isSelected: item.id == selected)
                                        .id(item.id)
                                        .contentShape(Rectangle())
                                        .onTapGesture { run(item) }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: selected) { _, id in
                        guard let id else { return }
                        withAnimation(.none) { proxy.scrollTo(id) }
                    }
                }
            }

            divider

            HStack(spacing: 8) {
                Text("↑↓ to move · ↵ to run")
                Spacer(minLength: 8)
                Text("> commands · # spaces")
            }
            .font(.system(size: 12))
            .foregroundStyle(AppPalette.textFaint)
            .padding(.horizontal, 14)
            .frame(height: 34)
        }
        .frame(maxWidth: Self.width)
        .background(AppPalette.overlay)
        .clipShape(RoundedRectangle(cornerRadius: AppSpacing.overlayCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppSpacing.overlayCornerRadius, style: .continuous)
                .strokeBorder(AppPalette.chipBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
    }

    private var divider: some View {
        Rectangle()
            .fill(AppPalette.divider)
            .frame(height: 1)
    }

    /// Closing first hands the keyboard back, so a command that moves focus
    /// itself (split, Space switch, Quick Open) wins.
    private func run(_ item: CommandPaletteItem) {
        let context = context
        palette.dismiss()
        switch item.source {
        case .space(let row):
            // Same as ⌃1–9: switching Spaces surfaces the terminal.
            context.editor.focusTerminal()
            context.projects.activate(row.namespace)
        case .command(let id):
            AppCommand.command(id).perform(context)
        }
    }
}

// MARK: - Row

private struct CommandPaletteRow: View {
    let item: CommandPaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            glyph
            highlightedTitle
                .lineLimit(1)
            if let hint = item.hint {
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let shortcut = item.shortcut {
                KeyHint(keys: shortcut, label: nil)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                .fill(isSelected ? AppPalette.paletteSelected : Color.clear)
        )
    }

    @ViewBuilder
    private var glyph: some View {
        switch item.source {
        case .space(let row):
            switch row.kind {
            case .home:
                SpaceMonogram(letter: "~", tint: AppPalette.textMuted)
            case .mainCheckout:
                SpaceMonogram(letter: SpaceMonogram.letter(for: row.title), tint: SpaceMonogram.tint(for: row.title))
            case .worktree:
                symbolTile("arrow.triangle.branch")
            }
        case .command(let id):
            symbolTile(AppCommand.command(id).systemImage)
        }
    }

    private func symbolTile(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(AppPalette.textMuted)
            .frame(width: 18, height: 18)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                    .fill(AppPalette.hover)
            )
    }

    private var highlightedTitle: Text {
        let matched = Set(item.matchedIndices)
        return item.title.enumerated().reduce(Text("")) { result, pair in
            let isMatch = matched.contains(pair.offset)
            return result + Text(String(pair.element))
                .font(.system(size: 13, weight: isMatch ? .semibold : .regular))
                .foregroundColor(isMatch ? AppPalette.accent : AppPalette.textPrimary)
        }
    }
}
