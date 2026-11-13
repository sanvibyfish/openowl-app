import SwiftUI
import CodeEditSourceEditor
import CodeEditLanguages

/// Bottom status bar — quiet Zed-style strip (REQ-011): location · branch,
/// remote count and openOwl's CPU / memory left; Claude incident, the
/// editor caret (file tab in front; word count for a Markdown preview) and
/// the command hint right. 30pt, 12pt muted text, no top divider.
struct StatusBarView: View {
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(ProjectStore.self) private var projectStore
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(ResourceMonitor.self) private var resourceMonitor
    @Environment(ClaudeStatusStore.self) private var claudeStatusStore
    @Environment(EditorStore.self) private var editorStore
    @Environment(CommandPaletteStore.self) private var commandPalette
    @Environment(AgentStatusStore.self) private var agents

    static let height: CGFloat = AppSpacing.statusBarHeight

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            StatusBarLocationLabel(
                path: abbreviatedActivePath,
                projectName: activeProjectName,
                branch: gitStore.statusSnapshot?.branch,
                changesCount: gitStore.statusSnapshot?.changeCount ?? 0
            )

            if !ghosttyManager.remoteOwners.isEmpty {
                StatusBarRemoteLabel(attachedCount: ghosttyManager.remoteOwners.count)
            }

            let working = agents.count(.working)
            let needsYou = agents.count(.needsYou)
            if working + needsYou > 0 {
                StatusBarAgentsLabel(working: working, needsYou: needsYou)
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

            if editorStore.front == .editor, !editorStore.isDiffActive,
               let url = editorStore.activeTabURL,
               let storage = editorStore.tabStorages[url] {
                if editorStore.showsMarkdownPreview {
                    StatusBarMarkdownWords(storage: storage)
                } else {
                    StatusBarEditorPosition(
                        url: url,
                        storage: storage,
                        cursor: editorStore.editorState.cursorPositions?.first
                    )
                }
            }

            Button {
                commandPalette.present()
            } label: {
                KeyHint(keys: AppCommand.command(.commandPalette).shortcut!.display, label: "Commands")
            }
            .buttonStyle(.plain)
            .help("Command Palette")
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

/// "N working · N needs you" while any agent pane is in either state (REQ-005).
private struct StatusBarAgentsLabel: View {
    let working: Int
    let needsYou: Int

    var body: some View {
        HStack(spacing: 6) {
            if working > 0 {
                Text("\(working) working")
                    .foregroundStyle(AppPalette.textSecondary)
            }
            if working > 0, needsYou > 0 {
                Text("·")
                    .foregroundStyle(AppPalette.textTertiary)
            }
            if needsYou > 0 {
                Text("\(needsYou) needs you")
                    .foregroundStyle(AppPalette.warning)
            }
        }
        .font(AppFonts.statusBar.monospacedDigit())
        .lineLimit(1)
        .help("Agent panes working or waiting for you; \(AppCommand.command(.jumpToAgent).shortcut!.display) jumps to the one waiting longest")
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

/// Keyboard hint: the keys in a bordered kbd box, then an optional label —
/// "⇧⌘P Commands" here, "⌘S save" in the editor header, "⌘P" in Files.
struct KeyHint: View {
    let keys: String
    let label: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(keys)
                .font(AppFonts.meta)
                .foregroundStyle(AppPalette.textMuted)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .overlay(
                    RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(AppPalette.chipBorder, lineWidth: 1)
                )
            if let label {
                Text(label)
                    .font(AppFonts.statusBar)
                    .foregroundStyle(AppPalette.textMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Ln 12, Col 4 · Swift · UTF-8 · LF" while a text file is in front of the
/// card. Files are only ever read and written as UTF-8.
private struct StatusBarEditorPosition: View {
    let url: URL
    let storage: NSTextStorage
    let cursor: CursorPosition?

    var body: some View {
        Text(parts.joined(separator: " · "))
            .font(AppFonts.statusBar.monospacedDigit())
            .foregroundStyle(AppPalette.textMuted)
            .lineLimit(1)
    }

    private var parts: [String] {
        var parts: [String] = []
        // Line / column stay unknown (-1) until the editor reports a caret.
        if let start = cursor?.start, start.line > 0, start.column > 0 {
            parts.append("Ln \(start.line), Col \(start.column)")
        }
        parts.append(languageName)
        parts.append("UTF-8")
        parts.append(lineEnding)
        return parts
    }

    private var languageName: String {
        let language = CodeLanguage.detectLanguageFrom(url: url)
        guard language.id != CodeLanguage.default.id else { return "Plain Text" }
        return language.tsName.prefix(1).uppercased() + language.tsName.dropFirst()
    }

    /// Looks at the start of the buffer only: this redraws on every caret
    /// move, and a mixed file is reported by its first line break anyway.
    private var lineEnding: String {
        let text = storage.string as NSString
        let head = NSRange(location: 0, length: min(text.length, 64 * 1024))
        return text.range(of: "\r\n", range: head).location == NSNotFound ? "LF" : "CRLF"
    }
}

/// "Markdown · 1,204 words" in place of Ln / Col while a Markdown tab shows
/// its preview. Counts the source; the preview is not typed into, and a
/// reload swaps the storage, which redraws this.
private struct StatusBarMarkdownWords: View {
    let storage: NSTextStorage

    var body: some View {
        let count = MarkdownDocument.wordCount(storage.string)
        Text("Markdown · \(count.formatted()) \(count == 1 ? "word" : "words")")
            .font(AppFonts.statusBar.monospacedDigit())
            .foregroundStyle(AppPalette.textMuted)
            .lineLimit(1)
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
