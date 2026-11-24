import SwiftUI

/// Status glyph for an agent pane (REQ-005): spinner while working (accent),
/// pulsing amber dot while it needs you, green check when done, hollow ring
/// when idle. Still under Reduce Motion.
struct AgentStatusGlyph: View {
    let state: AgentState
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        glyph
            .frame(width: size, height: size)
            .accessibilityLabel(Self.label(state))
    }

    @ViewBuilder
    private var glyph: some View {
        switch state {
        case .working:
            if reduceMotion {
                arc
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    let turns = timeline.date.timeIntervalSinceReferenceDate / AppMotion.agentSpinPeriod
                    arc.rotationEffect(.degrees(turns.truncatingRemainder(dividingBy: 1) * 360))
                }
            }
        case .needsYou:
            if reduceMotion {
                dot(opacity: 1)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate / AppMotion.agentPulsePeriod * 2 * .pi
                    dot(opacity: 0.55 + 0.45 * (0.5 + 0.5 * cos(phase)))
                }
            }
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.85, weight: .bold))
                .foregroundStyle(AppPalette.added)
        case .idle:
            Circle()
                .strokeBorder(AppPalette.textFaint, lineWidth: 1.2)
                .frame(width: size * 0.6, height: size * 0.6)
        }
    }

    private var arc: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(AppPalette.accent, style: StrokeStyle(lineWidth: max(1.5, size / 7), lineCap: .round))
            .padding(size / 10)
    }

    private func dot(opacity: Double) -> some View {
        Circle()
            .fill(AppPalette.warning)
            .frame(width: size * 0.6, height: size * 0.6)
            .opacity(opacity)
    }

    static func label(_ state: AgentState) -> String {
        switch state {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: "Done"
        case .idle: "Idle"
        }
    }
}

/// Sidebar "Agents" section (REQ-005): one row per agent pane, needs-you
/// first. Clicking a row brings its Space, tab and pane forward. The rows
/// take their own height up to `maxListHeight`, then scroll; the header
/// stays put and the Spaces list keeps the rest of the sidebar.
struct AgentsSection: View {
    /// Rows get at most this share of the sidebar height (FEAT-006 §3.7).
    static let maxListHeightFraction: CGFloat = 0.4

    let maxListHeight: CGFloat

    @Environment(AgentStatusStore.self) private var agents
    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(ProjectStore.self) private var projects
    @Environment(EditorStore.self) private var editor
    @Environment(InspectorStore.self) private var inspector
    @Environment(CommandPaletteStore.self) private var palette
    @Environment(\.openSettings) private var openSettings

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

    /// Needs you, working, done, idle; longest in its state first.
    private var rows: [(paneID: UUID, status: AgentPaneStatus)] {
        func rank(_ state: AgentState) -> Int {
            switch state {
            case .needsYou: 0
            case .working: 1
            case .done: 2
            case .idle: 3
            }
        }
        return agents.panes
            .filter { workspace.location(of: $0.key) != nil }
            .map { (paneID: $0.key, status: $0.value) }
            .sorted {
                rank($0.status.state) != rank($1.status.state)
                    ? rank($0.status.state) < rank($1.status.state)
                    : $0.status.since < $1.status.since
            }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 2) {
            header(needsYou: rows.contains { $0.status.state == .needsYou })
            if rows.isEmpty {
                Text("No agents. Claude Code and Codex panes show up here.")
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            } else {
                TimelineView(.periodic(from: .now, by: 15)) { timeline in
                    ScrollView(.vertical) {
                        VStack(spacing: 2) {
                            ForEach(rows, id: \.paneID) { row in
                                AgentRowView(
                                    status: row.status,
                                    meta: meta(for: row.paneID),
                                    now: timeline.date,
                                    action: { context.activatePane(row.paneID) }
                                )
                            }
                        }
                    }
                    // Ideal height is the rows' height; the cap turns the rest
                    // into scrolling.
                    .frame(maxHeight: maxListHeight)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }

    private func header(needsYou: Bool) -> some View {
        HStack(spacing: 0) {
            Text("Agents")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.textMuted)
            Spacer(minLength: 4)
            if needsYou {
                let jump = AppCommand.command(.jumpToAgent)
                Button {
                    jump.perform(context)
                } label: {
                    Text("Needs you · \(jump.shortcut!.display)")
                        .font(AppFonts.meta)
                        .foregroundStyle(AppPalette.warning)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                                .fill(AppPalette.warningBannerBackground)
                        )
                }
                .buttonStyle(.plain)
                .help(jump.title)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    /// "repository · branch" for a project Space, "Home" for the free terminal.
    private func meta(for paneID: UUID) -> String? {
        switch workspace.location(of: paneID)?.namespace {
        case .freeTerminal:
            return "Home"
        case .project(let id):
            guard let project = projects.projects.first(where: { $0.id == id }) else { return nil }
            let repository = project.worktreeOf.flatMap { root in projects.projects.first { $0.id == root } } ?? project
            let branch = project.isWorktree ? project.worktreeBranch : project.lastBranch
            return [repository.displayName, branch].compactMap { $0 }.joined(separator: " · ")
        case nil:
            return nil
        }
    }
}

private struct AgentRowView: View {
    let status: AgentPaneStatus
    let meta: String?
    let now: Date
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                AgentStatusGlyph(state: status.state, size: 12)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(status.agent.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppPalette.textPrimary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if let meta {
                            Text(meta)
                                .font(.system(size: 12))
                                .foregroundStyle(AppPalette.textFaint)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 4)
                        Text(Self.relative(status.since, now: now))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(AppPalette.textFaint)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    if let task = status.task {
                        Text(task)
                            .font(.system(size: 12))
                            .foregroundStyle(AppPalette.agentTask)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                    .fill(hovering ? AppPalette.hover : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .help([status.agent.displayName, AgentStatusGlyph.label(status.state), status.task].compactMap { $0 }.joined(separator: " · "))
    }

    /// Time in the current state: "now", "4m", "2h", "3d".
    static func relative(_ since: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86_400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86_400)d"
        }
    }
}
