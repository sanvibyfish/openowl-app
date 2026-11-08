import AppKit
import SwiftUI

/// The diff half of the main card (REQ-011 T5), shown while the diff tab is
/// selected. Renders `GitChangesStore`'s one selection — a working-tree
/// change, or the commit that a commit-file diff tab points into, scrolled
/// to that file. Stays mounted behind the terminal and the editor like they
/// do, so a commit-file click finds the commit diff already laid out.
///
/// Unified only: the side-by-side view was removed for the narrow dock
/// (FEAT-003, 2026-08-01), so there is no Unified / Split control.
struct DiffCard: View {
    @Environment(GitChangesStore.self) private var store
    @Environment(EditorStore.self) private var editorStore
    @State private var expandedHunks: Set<Int> = []
    @State private var fileLines: FileLinesState = .idle

    /// Backing state for "expand unmodified lines". `.failed` has to stay
    /// distinct from `.loading` — a single empty-array sentinel meant a file we
    /// could not read rendered a spinner forever.
    private enum FileLinesState {
        case idle
        case loading
        case loaded([String])
        case failed(String)
    }

    var body: some View {
        let sections = store.selectedCommitHash != nil && !store.commitDiffText.isEmpty
            ? splitDiffByFile(store.commitDiffText)
            : []
        VStack(spacing: 0) {
            if let tab = editorStore.diffTab {
                header(for: tab, sections: sections)
            }
            content(sections: sections)
        }
        .background(diffBgColor)
        .onChange(of: store.selectedChange?.id) { _, _ in
            expandedHunks.removeAll()
            fileLines = .idle
        }
        .onChange(of: store.selectedCommitHash) { _, _ in
            collapsedCommitFiles.removeAll()
            selectedCommitFilePath = nil
            scrollTarget = nil
        }
        // A commit-file diff tab: expand, highlight and scroll to its file.
        .onChange(of: editorStore.diffTab?.kind) { _, kind in
            guard case .diff(.commit(_, let path))? = kind else { return }
            selectedCommitFilePath = path
            collapsedCommitFiles.remove(path)
            scrollTarget = path
        }
    }

    // MARK: - Header

    /// File name, "dir · Staged" (or the commit), +N / −N, Open file and,
    /// for a working-tree change, Stage file / Unstage file.
    private func header(for tab: EditorTab, sections: [FileDiffSection]) -> some View {
        let info = headerInfo(for: tab, sections: sections)
        return HStack(spacing: 8) {
            Text(info.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.textPrimary)
                .lineLimit(1)
                .help(info.fileURL.path)

            if !info.meta.isEmpty {
                Text(info.meta)
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }

            if let counts = info.counts {
                HStack(spacing: 6) {
                    Text("+\(counts.added)").foregroundStyle(AppPalette.added)
                    Text("−\(counts.removed)").foregroundStyle(AppPalette.deleted)
                }
                .font(.system(size: 12, design: .monospaced))
                .fixedSize()
            }

            Spacer(minLength: 8)

            Button("Open file") {
                editorStore.open(info.fileURL, preview: false, focusEditor: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!FileManager.default.fileExists(atPath: info.fileURL.path))
            .help("Open \(info.fileURL.lastPathComponent) in an editor tab")

            if tab.kind == .diff(.workingTree), let change = store.selectedChange {
                let isStaged = change.section == .staged
                Button {
                    if isStaged { store.unstage(change) } else { store.stage(change) }
                } label: {
                    Text(isStaged ? "Unstage file" : "Stage file")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppPalette.primaryButtonText)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                                .fill(AppPalette.primaryButton)
                        )
                }
                .buttonStyle(.plain)
                .disabled(store.isRunningCommand)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: AppSpacing.cardHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }

    private struct HeaderInfo {
        let name: String
        let meta: String
        let counts: DiffLineCounts?
        let fileURL: URL
    }

    private func headerInfo(for tab: EditorTab, sections: [FileDiffSection]) -> HeaderInfo {
        switch tab.kind {
        case .diff(.commit(let hash, let path)):
            let short = String(hash.prefix(7))
            let state: String
            if store.isLoadingCommitDetail {
                state = "Loading commit \(short)…"
            } else if store.commitDetailErrorMessage != nil {
                state = "Diff unavailable · \(short)"
            } else {
                state = short
            }
            let section = sections.first { $0.path == path }
            return HeaderInfo(
                name: (path as NSString).lastPathComponent,
                meta: [Self.directory(of: path), state].filter { !$0.isEmpty }.joined(separator: " · "),
                counts: section.map { diffLineCounts($0.diff) },
                fileURL: tab.url
            )
        default:
            guard let change = store.selectedChange else {
                return HeaderInfo(name: tab.name, meta: "No changes", counts: nil, fileURL: tab.url)
            }
            let sectionLabel: String
            switch change.section {
            case .staged: sectionLabel = "Staged"
            case .modified: sectionLabel = "Unstaged"
            case .untracked: sectionLabel = "Untracked"
            }
            let fileURL = store.repositoryURL?.appendingPathComponent(change.path) ?? tab.url
            return HeaderInfo(
                name: (change.path as NSString).lastPathComponent,
                meta: [Self.directory(of: change.path), sectionLabel].filter { !$0.isEmpty }.joined(separator: " · "),
                counts: store.selectedDiffText.isEmpty || isImagePath(change.path)
                    ? nil
                    : diffLineCounts(store.selectedDiffText),
                fileURL: fileURL
            )
        }
    }

    private static func directory(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    // MARK: - Content

    @ViewBuilder
    private func content(sections: [FileDiffSection]) -> some View {
        if store.selectedCommitHash != nil, store.isLoadingCommitDetail {
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading commit diff…")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppPalette.textTertiary)
            }
            Spacer(minLength: 0)
        } else if store.selectedCommitHash != nil, !store.commitDiffText.isEmpty {
            commitDiffByFile(sections: sections)
                .id(store.selectedCommitHash)
        } else if let error = store.commitDetailErrorMessage,
                  store.selectedCommitHash != nil {
            Spacer(minLength: 0)
            EmptyStateView(
                "Could not load commit diff",
                subtitle: error,
                systemImage: "exclamationmark.triangle",
                density: .compact
            )
            Spacer(minLength: 0)
        } else if store.selectedCommitHash != nil {
            Spacer(minLength: 0)
            EmptyStateView(
                "No changes in this commit",
                subtitle: "This commit does not contain a patch",
                systemImage: "doc.text.magnifyingglass",
                density: .compact
            )
            Spacer(minLength: 0)
        } else if let change = store.selectedChange, isImagePath(change.path) {
            WorkingTreeImageDiffView(
                change: change,
                repositoryURL: store.repositoryURL
            )
        } else if store.selectedChange != nil, !store.selectedDiffText.isEmpty {
            singleFileDiff(store.selectedDiffText)
        } else if store.selectedChange != nil {
            Spacer(minLength: 0)
            EmptyStateView(
                "No diff output",
                systemImage: "doc.text",
                density: .compact
            )
            Spacer(minLength: 0)
        } else {
            Spacer(minLength: 0)
            EmptyStateView(
                "No diff to show",
                subtitle: "The file has no changes left. Pick a change or a commit file in Changes.",
                systemImage: "doc.text.magnifyingglass",
                density: .compact
            )
            Spacer(minLength: 0)
        }
    }

    // MARK: - Commit Diff (file-by-file sections)

    @State private var collapsedCommitFiles: Set<String> = []
    @State private var scrollTarget: String?
    @State private var selectedCommitFilePath: String?

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "bmp", "tiff", "webp", "heic", "ico", "svg", "icns"
    ]

    private func commitDiffByFile(sections: [FileDiffSection]) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                // Unified (single-column) + wrap — standard for narrow dock;
                // no side-by-side half-width / content-stretch horizontal scroll.
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections, id: \.path) { section in
                            commitFileSection(section)
                                .id(section.path)
                        }
                    }
                    .frame(minWidth: geo.size.width, maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                }
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(target, anchor: .top)
                        }
                        scrollTarget = nil
                    }
                }
            }
        }
    }

    private func commitFileSection(_ section: FileDiffSection) -> some View {
        let isCollapsed = collapsedCommitFiles.contains(section.path)
        let isImage = Self.imageExtensions.contains(
            URL(fileURLWithPath: section.path).pathExtension.lowercased()
        )
        let isBinary = !isImage && section.diff.contains("Binary files")
        let rows = (isCollapsed || isImage || isBinary) ? [] : parseUnified(section.diff)
        let lineLabel: String? = {
            if isImage { return "image" }
            if isBinary { return "binary" }
            if !isCollapsed {
                let n = rows.filter { $0.kind != .hunkHeader }.count
                return "\(n) lines"
            }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(AppFonts.badge.weight(.semibold))
                    .foregroundStyle(AppPalette.textTertiary)
                    .frame(width: 10)
                    .fixedSize()

                Text(commitStatusString(section.status))
                    .font(AppFonts.diffMeta)
                    .foregroundStyle(commitStatusColor(section.status))
                    .fixedSize()

                Text(section.path)
                    .font(AppFonts.diffCode.weight(.medium))
                    .foregroundStyle(AppPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(-1)
                    .help(section.path)

                if let lineLabel {
                    Text(lineLabel)
                        .font(AppFonts.badge)
                        .foregroundStyle(AppPalette.textTertiary)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                selectedCommitFilePath == section.path
                    ? AppPalette.accent.opacity(0.10)
                    : AppPalette.elevated
            )
            .contentShape(Rectangle())
            .onTapGesture {
                selectedCommitFilePath = section.path
                if collapsedCommitFiles.contains(section.path) {
                    collapsedCommitFiles.remove(section.path)
                } else {
                    collapsedCommitFiles.insert(section.path)
                }
            }

            if !isCollapsed {
                if isImage {
                    commitImageView(section: section)
                } else if isBinary {
                    Text("Binary file changed")
                        .font(AppFonts.secondaryLabel)
                        .foregroundStyle(AppPalette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else {
                    unifiedDiffRows(rows, allowsExpansion: false)
                }
            }

            PanelDivider()
        }
    }

    private func commitImageView(section: FileDiffSection) -> some View {
        CommitImageDiffView(
            hash: store.selectedCommitHash ?? "",
            path: section.path,
            status: section.status,
            repositoryURL: store.repositoryURL
        )
    }

    private func commitStatusString(_ status: DiffFileStatus) -> String {
        switch status {
        case .added: return "ADDED"
        case .deleted: return "DELETED"
        case .renamed: return "RENAMED"
        case .modified: return "MODIFIED"
        }
    }

    // MARK: - Unified (inline) Diff
    //
    // Single column like VS Code / GitHub mobile — fill the card width, wrap
    // long lines: old / new line-number gutters, tinted added / removed rows.

    /// Expanding pulls context from the file on disk, so it is only correct for
    /// the working-tree section. `.staged` diffs HEAD against the index, and the
    /// disk copy can be ahead of the index — filling from it would present
    /// unstaged edits as staged context, right where the user decides what to
    /// commit. `.untracked` has no baseline to expand against.
    private func singleFileDiff(_ diffText: String) -> some View {
        let rows = parseUnified(diffText)
        let canExpand = store.selectedChange?.section == .modified
        return ScrollView(.vertical, showsIndicators: true) {
            unifiedDiffRows(rows, allowsExpansion: canExpand)
        }
    }

    /// - Parameter allowsExpansion: only the working-tree diff can expand
    ///   unmodified lines. `fileLines` reads the file off disk, which is the
    ///   right source there and the wrong one for a commit — and `hunkIndex`
    ///   restarts at 0 per file, so a commit's sections would collide on the
    ///   shared `expandedHunks`. Expanding a commit needs `git show <hash>:<path>`;
    ///   until that exists, don't offer the affordance.
    @ViewBuilder
    private func unifiedDiffRows(
        _ rows: [UnifiedDiffRow],
        allowsExpansion: Bool
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                if row.kind == .hunkHeader {
                    if allowsExpansion,
                       expandedHunks.contains(row.hunkIndex),
                       case .loaded(let lines) = fileLines {
                        // The disk copy can be shorter than the diff expects
                        // (file edited or truncated since the diff was taken).
                        // Say so — filling the gap with blank lines renders as
                        // real, line-numbered empty lines from the file.
                        if row.newStartLine - 1 <= lines.count {
                            let oldOffset = row.oldStartLine - row.newStartLine
                            ForEach(row.prevNewEnd..<row.newStartLine, id: \.self) { lineNo in
                                unifiedLineRow(
                                    oldLineNo: lineNo + oldOffset,
                                    newLineNo: lineNo,
                                    content: lines[lineNo - 1],
                                    kind: .context
                                )
                            }
                        } else {
                            hunkNoticeBar("File changed on disk — refresh to expand")
                        }
                    } else if allowsExpansion,
                              expandedHunks.contains(row.hunkIndex),
                              case .loading = fileLines {
                        hunkNoticeBar("Loading unmodified lines…", showsSpinner: true)
                    } else if allowsExpansion,
                              expandedHunks.contains(row.hunkIndex),
                              case .failed(let message) = fileLines {
                        hunkNoticeBar("\(message) — click to retry", isRetry: row.hunkIndex)
                    } else if row.skippedLines > 0 {
                        // Rendered even when expansion is off: this bar is the
                        // only thing marking where the line numbers jump.
                        hunkHeaderBar(
                            skippedLines: row.skippedLines,
                            hunkIndex: row.hunkIndex,
                            isInteractive: allowsExpansion
                        )
                    }
                } else {
                    unifiedLineRow(
                        oldLineNo: row.oldLineNo,
                        newLineNo: row.newLineNo,
                        content: row.content,
                        kind: row.kind
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func unifiedLineRow(
        oldLineNo: Int?,
        newLineNo: Int?,
        content: String,
        kind: DiffRowKind
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(unifiedGutterColor(kind))
                .frame(width: 3)

            Text(oldLineNo.map { String($0) } ?? "")
                .font(AppFonts.diffCode)
                .foregroundStyle(AppPalette.textTertiary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
                .padding(.trailing, 4)
                .padding(.top, 1)

            Text(newLineNo.map { String($0) } ?? "")
                .font(AppFonts.diffCode)
                .foregroundStyle(AppPalette.textTertiary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
                .padding(.trailing, 6)
                .padding(.top, 1)

            Text(unifiedPrefix(kind))
                .font(AppFonts.diffCode.weight(.semibold))
                .foregroundStyle(unifiedGutterColor(kind))
                .frame(width: 12, alignment: .center)
                .padding(.top, 1)

            Text(highlightCode(content.isEmpty ? " " : content))
                .font(AppFonts.diffCode)
                // Wrap to pane width — no mid-line clip, no forced horizontal scroll.
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
                .padding(.vertical, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(unifiedRowBackground(kind))
    }

    private func unifiedPrefix(_ kind: DiffRowKind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "−"
        case .context, .hunkHeader: return " "
        }
    }

    /// Also tints the +/− glyph. The context case differs on paper (tertiary vs
    /// clear) but context's prefix is a space, which has no ink either way.
    private func unifiedGutterColor(_ kind: DiffRowKind) -> Color {
        switch kind {
        case .added: return AppPalette.added
        case .removed: return AppPalette.deleted
        case .context, .hunkHeader: return .clear
        }
    }

    private func unifiedRowBackground(_ kind: DiffRowKind) -> Color {
        switch kind {
        case .added: return AppPalette.added.opacity(0.12)
        case .removed: return AppPalette.deleted.opacity(0.12)
        // hunkHeader never reaches here — those rows render as hunkHeaderBar,
        // which paints its own background.
        case .context, .hunkHeader: return diffBgColor
        }
    }

    private func commitStatusColor(_ status: DiffFileStatus) -> Color {
        switch status {
        case .added: return .green
        case .deleted: return .red
        case .modified: return .yellow
        case .renamed: return .blue
        }
    }

    @ViewBuilder
    private func hunkHeaderBar(
        skippedLines: Int,
        hunkIndex: Int,
        isInteractive: Bool
    ) -> some View {
        let label = HStack(spacing: 8) {
            if isInteractive {
                Image(systemName: "chevron.down")
                    .font(AppFonts.tinyIcon)
                    .foregroundStyle(AppPalette.textTertiary)
            }
            Text("\(skippedLines) unmodified lines")
                .font(AppFonts.secondaryLabel)
                .foregroundStyle(AppPalette.textSecondary)
            if isInteractive {
                Image(systemName: "chevron.down")
                    .font(AppFonts.tinyIcon)
                    .foregroundStyle(AppPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 24)

        if isInteractive {
            Button {
                loadFileIfNeeded()
                expandedHunks.insert(hunkIndex)
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(AppPalette.elevated)
        } else {
            label.background(AppPalette.elevated)
        }
    }

    /// Inline status row occupying a hunk's slot. `isRetry` makes it re-trigger
    /// the read for that hunk.
    @ViewBuilder
    private func hunkNoticeBar(
        _ text: String,
        showsSpinner: Bool = false,
        isRetry: Int? = nil
    ) -> some View {
        let label = HStack(spacing: 8) {
            if showsSpinner {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(AppFonts.caption)
                .foregroundStyle(AppPalette.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 28)
        .padding(.horizontal, 10)

        if let hunkIndex = isRetry {
            Button {
                loadFileIfNeeded()
                expandedHunks.insert(hunkIndex)
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(AppPalette.elevated)
        } else {
            label.background(AppPalette.elevated)
        }
    }

    private func loadFileIfNeeded() {
        // .failed is retryable — the read can lose a race with a write, and the
        // expand button is the only way back in.
        switch fileLines {
        case .loading, .loaded: return
        case .idle, .failed: break
        }
        guard let repoURL = store.repositoryURL,
              let path = store.selectedChange?.path else { return }
        let fileURL = repoURL.appendingPathComponent(path)
        fileLines = .loading // also prevents duplicate loads while async in flight
        Task {
            // do/catch rather than try? — "permission denied" and "not valid
            // UTF-8" need different actions from the user, and the failure state
            // carries the message so it can be shown in place.
            let outcome: (lines: [String]?, error: String?) = await Task.detached(
                priority: .userInitiated
            ) {
                do {
                    let text = try String(contentsOf: fileURL, encoding: .utf8)
                    return (text.components(separatedBy: "\n"), nil)
                } catch {
                    return (nil, error.localizedDescription)
                }
            }.value

            // Selection moved while the read was in flight. Return without
            // touching state — onChange already reset it, and writing .idle here
            // would clobber the .loading of whatever the user picked next.
            guard store.selectedChange?.path == path else { return }

            if let lines = outcome.lines {
                fileLines = .loaded(lines)
            } else {
                fileLines = .failed(outcome.error ?? "Could not read \(fileURL.lastPathComponent)")
            }
        }
    }

    // MARK: - Diff Parsing (unified)

    private enum DiffRowKind { case context, added, removed, hunkHeader }

    private struct UnifiedDiffRow {
        let oldLineNo: Int?
        let newLineNo: Int?
        let content: String
        let kind: DiffRowKind
        var skippedLines: Int = 0
        var hunkIndex: Int = 0
        var newStartLine: Int = 0
        var oldStartLine: Int = 0
        var prevNewEnd: Int = 0
    }

    private func parseUnified(_ diffText: String) -> [UnifiedDiffRow] {
        var rows: [UnifiedDiffRow] = []
        var oldNo = 0, newNo = 0
        var prevNewEnd = 1 // 1-based: next expected new line
        var hunkIdx = 0

        for line in diffText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if isDiffMeta(line) { continue }
            // git diff ends with a newline, so the split yields a trailing empty
            // element. A real blank context line arrives as " ", never "", so
            // dropping empties here cannot swallow content.
            if line.isEmpty { continue }
            // "\ No newline at end of file" is an annotation, not a line of the
            // file. Rendering it as context also pushed prevNewEnd forward and
            // made the next hunk under-count its skipped lines.
            if line.hasPrefix("\\") { continue }
            if line.hasPrefix("@@") {
                let newOldStart: Int
                let newNewStart: Int
                if let m1 = line.range(of: #"-(\d+)"#, options: .regularExpression),
                   let m2 = line.range(of: #"\+(\d+)"#, options: .regularExpression) {
                    newOldStart = Int(line[m1].dropFirst()) ?? 1
                    newNewStart = Int(line[m2].dropFirst()) ?? 1
                } else {
                    newOldStart = oldNo
                    newNewStart = newNo
                }
                let skipped = max(0, newNewStart - prevNewEnd)
                oldNo = newOldStart
                newNo = newNewStart
                var row = UnifiedDiffRow(
                    oldLineNo: nil,
                    newLineNo: nil,
                    content: line,
                    kind: .hunkHeader
                )
                row.skippedLines = skipped
                row.hunkIndex = hunkIdx
                row.newStartLine = newNewStart
                row.oldStartLine = newOldStart
                row.prevNewEnd = prevNewEnd
                rows.append(row)
                hunkIdx += 1
                continue
            }
            if line.hasPrefix("-") {
                rows.append(UnifiedDiffRow(
                    oldLineNo: oldNo,
                    newLineNo: nil,
                    content: String(line.dropFirst()),
                    kind: .removed
                ))
                oldNo += 1
            } else if line.hasPrefix("+") {
                rows.append(UnifiedDiffRow(
                    oldLineNo: nil,
                    newLineNo: newNo,
                    content: String(line.dropFirst()),
                    kind: .added
                ))
                newNo += 1
                prevNewEnd = newNo
            } else {
                let c = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                rows.append(UnifiedDiffRow(
                    oldLineNo: oldNo,
                    newLineNo: newNo,
                    content: c,
                    kind: .context
                ))
                oldNo += 1
                newNo += 1
                prevNewEnd = newNo
            }
        }
        return rows
    }

    private func isDiffMeta(_ line: String) -> Bool {
        line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ")
            || line.hasPrefix("old mode") || line.hasPrefix("new mode") || line.hasPrefix("new file mode")
            || line.hasPrefix("deleted file mode") || line.hasPrefix("similarity index")
            || line.hasPrefix("rename ") || line.hasPrefix("copy ")
    }

    // MARK: - Syntax Highlighting

    private var selectedFileExtension: String? {
        guard let path = store.selectedChange?.path, let ext = path.split(separator: ".").last else { return nil }
        let n = ext.lowercased(); return n.isEmpty ? nil : n
    }

    private func highlightCode(_ code: String) -> AttributedString {
        let text = code.isEmpty ? " " : code
        var attr = AttributedString(text)
        attr.foregroundColor = diffTextColor
        guard let ext = selectedFileExtension else { return attr }
        if let cp = commentPattern(for: ext) { applyHL(cp, Color(nsColor: AppEditorTheme.comment), &attr, text) }
        applyHL(#"\"([^\"\\]|\\.)*\"|'([^'\\]|\\.)*'"#, Color(nsColor: AppEditorTheme.string), &attr, text)
        if let kp = keywordPattern(for: ext) { applyHL(kp, Color(nsColor: AppEditorTheme.keyword), &attr, text) }
        applyHL(#"\b\d+(\.\d+)?\b"#, Color(nsColor: AppEditorTheme.number), &attr, text)
        return attr
    }

    private func applyHL(_ pattern: String, _ color: Color, _ attr: inout AttributedString, _ text: String) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(match.range, in: text), let ar = Range(r, in: attr) else { continue }
            attr[ar].foregroundColor = color
        }
    }

    private func keywordPattern(for ext: String) -> String? {
        switch ext {
        case "swift": return #"\b(import|let|var|func|struct|class|enum|protocol|extension|if|else|for|while|switch|case|default|guard|return|defer|do|catch|throw|throws|try|async|await|actor|where|in|self|Self|true|false|nil|private|public|internal|static|override)\b"#
        case "ts", "tsx", "js", "jsx": return #"\b(import|from|export|const|let|var|function|class|interface|type|if|else|for|while|switch|case|default|return|try|catch|throw|async|await|new|typeof|this|true|false|null|undefined)\b"#
        case "py": return #"\b(import|from|as|def|class|if|elif|else|for|while|return|try|except|finally|raise|with|lambda|async|await|yield|True|False|None|self)\b"#
        case "go": return #"\b(package|import|func|type|struct|interface|var|const|if|else|for|switch|case|default|return|defer|go|range|map|chan|select|true|false|nil)\b"#
        case "rs": return #"\b(use|mod|fn|struct|enum|impl|trait|let|mut|if|else|for|while|loop|match|return|pub|async|await|move|self|Self|true|false)\b"#
        case "c", "h", "cpp", "hpp", "cc": return #"\b(include|define|typedef|struct|enum|class|if|else|for|while|switch|case|return|static|const|void|int|char|float|double|bool|auto|true|false|NULL)\b"#
        case "yaml", "yml": return #"\b(true|false|null|yes|no|on|off)\b"#
        default: return nil
        }
    }

    private func commentPattern(for ext: String) -> String? {
        switch ext {
        case "swift", "ts", "tsx", "js", "jsx", "go", "rs", "java", "kt", "c", "h", "cpp", "hpp", "cc": return #"//.*$"#
        case "py", "sh", "zsh", "bash", "rb", "yaml", "yml", "toml": return #"#.*$"#
        default: return nil
        }
    }

    private func isImagePath(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return Self.imageExtensions.contains(ext)
    }

    // MARK: - Diff Helpers

    /// The card background: the diff sits in the main card like the editor.
    private let diffBgColor = AppPalette.card
    private let diffTextColor = AppPalette.textPrimary
}

// MARK: - Line Counts

struct DiffLineCounts: Equatable {
    let added: Int
    let removed: Int
}

/// +N / −N of a one-file unified diff. Counts inside hunks only, so the
/// `--- a/` / `+++ b/` header lines (and a removed line that itself begins
/// with "-- ") are not mistaken for each other.
func diffLineCounts(_ diff: String) -> DiffLineCounts {
    var added = 0
    var removed = 0
    var inHunk = false
    for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.hasPrefix("@@") {
            inHunk = true
        } else if line.hasPrefix("diff ") {
            inHunk = false
        } else if inHunk, line.hasPrefix("+") {
            added += 1
        } else if inHunk, line.hasPrefix("-") {
            removed += 1
        }
    }
    return DiffLineCounts(added: added, removed: removed)
}

// MARK: - Working Tree Image Diff View

private struct WorkingTreeImageDiffView: View {
    let change: GitFileChange
    let repositoryURL: URL?

    @State private var newImage: NSImage?
    @State private var oldImage: NSImage?
    @State private var loaded = false

    private var isNew: Bool { change.workTreeStatus == "?" || change.indexStatus == "A" }
    private var isDeleted: Bool { change.workTreeStatus == "D" }

    var body: some View {
        HStack(spacing: 0) {
            // Left: old version (from HEAD)
            imageSide(
                label: isNew ? nil : "Before",
                color: .red,
                image: isNew ? nil : oldImage,
                placeholder: isNew ? "(new file)" : nil
            )

            Rectangle().fill(AppPalette.border).frame(width: 1)

            // Right: current working tree version
            imageSide(
                label: isDeleted ? nil : "After",
                color: .green,
                image: isDeleted ? nil : newImage,
                placeholder: isDeleted ? "(deleted)" : nil
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: change.id) {
            await loadImages()
        }
    }

    private func imageSide(label: String?, color: Color, image: NSImage?, placeholder: String?) -> some View {
        ZStack {
            if let image {
                VStack(spacing: 4) {
                    if let label {
                        Text(label)
                            .font(AppFonts.badge.weight(.bold))
                            .foregroundStyle(color)
                    }
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(color.opacity(0.3), lineWidth: 1)
                        )
                }
                .padding(12)
            } else if let placeholder {
                Text(placeholder)
                    .font(AppFonts.caption)
                    .foregroundStyle(AppPalette.textTertiary)
            } else if !loaded {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color.opacity(image != nil ? 0.04 : 0.02))
    }

    private func loadImages() async {
        guard let repositoryURL else { loaded = true; return }

        // Current file from disk
        if !isDeleted {
            let fileURL = repositoryURL.appendingPathComponent(change.path)
            newImage = NSImage(contentsOf: fileURL)
        }

        // Old version from HEAD
        if !isNew {
            let git = GitService(workingDirectory: repositoryURL)
            let ref = change.section == .staged ? "HEAD" : "HEAD"
            if let data = try? await git.fileData(at: ref, path: change.path) {
                oldImage = NSImage(data: data)
            }
        }

        loaded = true
    }
}

// MARK: - Commit Image Diff View

private struct CommitImageDiffView: View {
    let hash: String
    let path: String
    let status: DiffFileStatus
    let repositoryURL: URL?

    @State private var newImage: NSImage?
    @State private var oldImage: NSImage?
    @State private var loaded = false
    @State private var loadError: String?

    var body: some View {
        HStack(spacing: 0) {
            // Left side (old / before)
            imageSide(
                label: status == .added ? nil : "Before",
                color: .red,
                image: status == .added ? nil : oldImage,
                placeholder: status == .added ? "(new file)" : nil
            )

            Rectangle().fill(AppPalette.border).frame(width: 1)

            // Right side (new / after)
            imageSide(
                label: status == .deleted ? nil : "After",
                color: .green,
                image: status == .deleted ? nil : newImage,
                placeholder: status == .deleted ? "(deleted)" : nil
            )
        }
        .frame(height: 200)
        .task(id: hash + path) {
            await loadImages()
        }
    }

    private func imageSide(label: String?, color: Color, image: NSImage?, placeholder: String?) -> some View {
        ZStack {
            if let image {
                VStack(spacing: 4) {
                    if let label {
                        Text(label)
                            .font(AppFonts.badge.weight(.bold))
                            .foregroundStyle(color)
                    }
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(color.opacity(0.3), lineWidth: 1)
                        )
                }
                .padding(8)
            } else if let placeholder {
                Text(placeholder)
                    .font(AppFonts.caption)
                    .foregroundStyle(AppPalette.textTertiary)
            } else if !loaded {
                ProgressView().controlSize(.small)
            } else {
                Text(loadError ?? "Image unavailable")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppPalette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color.opacity(image != nil ? 0.04 : 0.02))
    }

    private func loadImages() async {
        guard let repositoryURL, !hash.isEmpty else { loaded = true; return }
        let git = GitService(workingDirectory: repositoryURL)

        if status != .deleted {
            do {
                let data = try await git.fileData(at: hash, path: path)
                newImage = NSImage(data: data)
            } catch {
                loadError = "Failed to load image"
            }
        }

        if status != .added {
            do {
                let data = try await git.fileData(at: "\(hash)^", path: path)
                oldImage = NSImage(data: data)
            } catch {
                if loadError == nil { loadError = "Failed to load image" }
            }
        }

        loaded = true
    }
}

// MARK: - Split Diff by File

enum DiffFileStatus: Character {
    case added = "A"
    case modified = "M"
    case deleted = "D"
    case renamed = "R"
}

struct FileDiffSection: Identifiable {
    let path: String
    let status: DiffFileStatus
    let diff: String
    var id: String { path }
}

func splitDiffByFile(_ fullDiff: String) -> [FileDiffSection] {
    let lines = fullDiff.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var sections: [FileDiffSection] = []
    var currentPath = ""
    var currentStatus: DiffFileStatus = .modified
    var currentLines: [String] = []

    for line in lines {
        if line.hasPrefix("diff --git ") {
            // Flush previous
            if !currentPath.isEmpty {
                sections.append(FileDiffSection(path: currentPath, status: currentStatus, diff: currentLines.joined(separator: "\n")))
            }
            // Parse path: "diff --git a/foo b/foo" → "foo"
            // Use " b/" separator (not space split) to handle paths with spaces
            if let bRange = line.range(of: " b/", options: .backwards) {
                currentPath = String(line[line.index(bRange.lowerBound, offsetBy: 3)...])
            } else if let bRange = line.range(of: " \"b/", options: .backwards) {
                let quotedPath = String(line[line.index(after: bRange.lowerBound)...])
                let decodedPath = GitService.decodeGitPath(quotedPath)
                currentPath = decodedPath.hasPrefix("b/") ? String(decodedPath.dropFirst(2)) : "unknown"
            } else {
                currentPath = "unknown"
            }
            currentStatus = .modified
            currentLines = []
        } else if line.hasPrefix("new file") {
            currentStatus = .added
        } else if line.hasPrefix("deleted file") {
            currentStatus = .deleted
        } else if line.hasPrefix("rename ") || line.hasPrefix("similarity index") {
            currentStatus = .renamed
        } else {
            currentLines.append(line)
        }
    }

    // Flush last
    if !currentPath.isEmpty {
        sections.append(FileDiffSection(path: currentPath, status: currentStatus, diff: currentLines.joined(separator: "\n")))
    }

    return sections
}

