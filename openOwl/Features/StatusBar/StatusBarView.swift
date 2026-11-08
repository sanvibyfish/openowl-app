import SwiftUI

/// Bottom status bar — quiet Zed-style strip (REQ-011): location · branch,
/// remote count and openOwl's CPU / memory left; Claude incident and the
/// command hint right. 30pt, 12pt muted text, no top divider.
struct StatusBarView: View {
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(ProjectStore.self) private var projectStore
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(ResourceMonitor.self) private var resourceMonitor
    @Environment(ClaudeStatusStore.self) private var claudeStatusStore

    static let height: CGFloat = AppSpacing.statusBarHeight

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            StatusBarLocationLabel(
                path: abbreviatedActivePath,
                projectName: activeProjectName,
                branch: gitStore.statusSnapshot?.branch,
                changesCount: totalChangesCount
            )

            if !ghosttyManager.remoteOwners.isEmpty {
                StatusBarRemoteLabel(attachedCount: ghosttyManager.remoteOwners.count)
            }

            if let usage = resourceMonitor.latestUsage {
                Text(usage.statusBarText)
                    .font(AppFonts.statusBar.monospacedDigit())
                    .foregroundStyle(AppPalette.textMuted)
                    .lineLimit(1)
                    .help("openOwl and the processes running in its terminals, sampled every minute")
            }

            Spacer(minLength: 8)

            #if DEBUG
            MetalStatsView()
            #endif

            if claudeStatusStore.shouldShowIncidentBanner {
                StatusBarClaudeIncidentChip()
            }

            StatusBarCommandHint()
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background(AppPalette.elevated)
    }

    private var activeProjectName: String? {
        guard let id = projectStore.activeProjectID else { return nil }
        return projectStore.projects.first(where: { $0.id == id })?.displayName
    }

    private var abbreviatedActivePath: String? {
        guard let url = projectStore.activeProjectURL else {
            if projectStore.activeFreeTerminalID != nil {
                return "~"
            }
            return nil
        }
        return (url.standardizedFileURL.path as NSString).abbreviatingWithTildeInPath
    }

    private var totalChangesCount: Int {
        guard let snapshot = gitStore.statusSnapshot else { return 0 }
        return snapshot.staged.count
            + snapshot.modified.count
            + snapshot.untracked.count
    }
}

// MARK: - Location (left)

/// Shown while any pane has a remote client attached (REQ-010).
private struct StatusBarRemoteLabel: View {
    let attachedCount: Int

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(AppPalette.remote)
                .frame(width: 6, height: 6)
            Text("Remote · \(attachedCount) attached")
                .font(AppFonts.statusBar)
                .foregroundStyle(AppPalette.textSecondary)
                .lineLimit(1)
        }
        .help("Panes a remote openowl client is attached to")
    }
}

private struct StatusBarLocationLabel: View {
    let path: String?
    let projectName: String?
    let branch: String?
    let changesCount: Int

    var body: some View {
        HStack(spacing: 6) {
            if let path {
                Text(path)
                    .font(AppFonts.statusBar)
                    .foregroundStyle(AppPalette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }

            if let projectName {
                bullet
                Text(projectName)
                    .font(AppFonts.statusBar.weight(.medium))
                    .foregroundStyle(AppPalette.textSecondary)
                    .lineLimit(1)
            }

            if let branch {
                bullet
                Image(systemName: "arrow.triangle.branch")
                    .font(AppFonts.toolbarIcon)
                    .foregroundStyle(AppPalette.textTertiary)
                Text(branch)
                    .font(AppFonts.statusBar)
                    .foregroundStyle(AppPalette.textSecondary)
                    .lineLimit(1)

                if changesCount > 0 {
                    Text("\(changesCount)")
                        .font(AppFonts.badge)
                        .foregroundStyle(AppPalette.textSecondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(AppPalette.textTertiary.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
            }
        }
    }

    private var bullet: some View {
        Text("·")
            .font(AppFonts.statusBar)
            .foregroundStyle(AppPalette.textTertiary)
    }
}

// MARK: - Right

/// Claude status incident (REQ-006). Click opens the incident; Dismiss hides it
/// until the next incident.
private struct StatusBarClaudeIncidentChip: View {
    @Environment(ClaudeStatusStore.self) private var claudeStatusStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(claudeStatusStore.bannerIncidentURL)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(AppFonts.toolbarIcon)
                Text(claudeStatusStore.bannerTitle)
                    .font(AppFonts.statusBar)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(AppPalette.warning)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                    .fill(AppPalette.warning.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                    .strokeBorder(AppPalette.warning.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(claudeStatusStore.bannerTitle)
        .contextMenu {
            Button("Open status page") {
                openURL(claudeStatusStore.bannerIncidentURL)
            }
            Button("Dismiss") {
                claudeStatusStore.dismissCurrentIncident()
            }
        }
    }
}

/// "⌘⇧P Commands" — the palette itself arrives with REQ-011 T6.
private struct StatusBarCommandHint: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("⌘⇧P")
                .font(AppFonts.meta)
                .foregroundStyle(AppPalette.textMuted)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .overlay(
                    RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(AppPalette.chipBorder, lineWidth: 1)
                )
            Text("Commands")
                .font(AppFonts.statusBar)
                .foregroundStyle(AppPalette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Metal Stats (DEBUG only)

#if DEBUG
private struct MetalStatsView: View {
    @Environment(GhosttyAppManager.self) private var manager
    @State private var total = 0
    @State private var active = 0

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(active <= 1 ? Color.green : Color.orange)
                .frame(width: 6, height: 6)
            Text("Metal \(active)/\(total)")
                .font(Font.system(.caption, design: .monospaced))
        }
        .foregroundStyle(AppPalette.textTertiary)
        .help("Active/Total Metal surfaces (ideal: 1 active)")
        .onAppear { refresh() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            refresh()
        }
    }

    private func refresh() {
        let stats = manager.surfaceStats
        total = stats.total
        active = stats.active
    }
}
#endif
