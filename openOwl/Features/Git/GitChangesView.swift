import AppKit
import Foundation
import SwiftUI

/// Changes inspector (REQ-011): header, commit box, the staged and unstaged
/// lists and History (the Git Graph). A changed file or a file of an
/// expanded commit opens as a diff tab in the main card (`DiffCard`); the
/// file whose diff that tab shows is highlighted here.
struct GitChangesView: View {
    @Environment(GitChangesStore.self) private var store
    @Environment(ProjectStore.self) private var projectStore
    @Environment(InspectorStore.self) private var inspectorStore
    @Environment(EditorStore.self) private var editorStore
    @State private var confirmationAction: GitConfirmationAction?
    @State private var selectedIDs: Set<String> = []
    @State private var lastClickedID: String?
    @FocusState private var commitFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header

            commitArea

            PanelDivider()

            ScrollView {
                VStack(spacing: 0) {
                    stagedSection
                    changesSection
                    historySection
                }
                .padding(.vertical, 2)
            }
            .scrollEdgeEffectIfAvailable(for: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Error/Info banners
            if let errorMessage = store.errorMessage {
                statusBanner(text: errorMessage, color: .red) {
                    store.clearErrorMessage()
                }
            } else if let infoMessage = store.infoMessage {
                statusBanner(text: infoMessage, color: .green) {
                    store.clearInfoMessage()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(AppPalette.base)
        .onAppear {
            syncRepositoryIfActive()
        }
        .onChange(of: store.selectedCommitHash) { _, hash in
            guard hash != nil else { return }
            selectedIDs.removeAll()
            lastClickedID = nil
        }
        .onChange(of: allChangeIDs) { _, ids in
            selectedIDs.formIntersection(ids)
            if let lastClickedID, !ids.contains(lastClickedID) {
                self.lastClickedID = nil
            }
        }
        .alert("Confirm Action", isPresented: isShowingConfirmation, presenting: confirmationAction) { action in
            confirmationButtons(for: action)
        } message: { action in
            Text(confirmationMessage(for: action))
        }
    }

    private func syncRepositoryIfActive() {
        guard inspectorStore.isExpanded && inspectorStore.activeTab == .changes else { return }
        guard let url = projectStore.activeProjectURL else { return }
        store.setPreferredDirectory(url)
    }

    // MARK: - Header

    /// "Changes", "branch · ↑N ↓N", then pull, push and refresh.
    private var header: some View {
        HStack(spacing: 8) {
            Text("Changes")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.textPrimary)

            if let snapshot = store.statusSnapshot {
                Text(branchMeta(snapshot))
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(snapshot.branch)
            }

            Spacer(minLength: 8)

            SidebarIconButton(systemImage: "arrow.down", help: "Pull") {
                store.pull()
            }
            .disabled(store.isRunningCommand)

            SidebarIconButton(systemImage: "arrow.up", help: "Push") {
                store.push()
            }
            .disabled(store.isRunningCommand)

            Button { store.refreshNow() } label: {
                SpinningIcon(systemName: "arrow.clockwise", isSpinning: store.isRefreshing)
            }
            .buttonStyle(.icon(font: .system(size: 12), size: 26))
            .help("Refresh")
            .accessibilityLabel("Refresh")
            .disabled(store.isRefreshing || store.isRunningCommand)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: AppSpacing.cardHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }

    private func branchMeta(_ snapshot: GitStatusSnapshot) -> String {
        var parts = [snapshot.branch]
        if snapshot.aheadCount > 0 { parts.append("↑\(snapshot.aheadCount)") }
        if snapshot.behindCount > 0 { parts.append("↓\(snapshot.behindCount)") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Commit Area (compact, web-style)

    private var commitArea: some View {
        @Bindable var store = store
        return VStack(spacing: 6) {
            // Commit message with inline AI generate button
            ZStack(alignment: .topTrailing) {
                TextEditor(text: $store.commitMessage)
                    .font(AppFonts.secondaryLabel)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .frame(height: store.commitMessage.contains("\n") ? 48 : 26)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .padding(.trailing, 22)
                    .background(AppPalette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                            .stroke(
                                commitFieldFocused ? AppPalette.accent.opacity(0.45) : AppPalette.border,
                                lineWidth: 1
                            )
                    )
                    .focused($commitFieldFocused)
                    .overlay(alignment: .topLeading) {
                        if store.commitMessage.isEmpty {
                            Text("Commit message")
                                .font(AppFonts.secondaryLabel)
                                .foregroundStyle(AppPalette.textTertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .allowsHitTesting(false)
                        }
                    }

                if store.isGeneratingMessage {
                    Button {
                        store.cancelGenerateCommitMessage()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(AppFonts.smallIcon)
                            .foregroundStyle(AppPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 22, height: 22)
                    .padding(2)
                    .help("Stop generating")
                    .accessibilityLabel("Stop generating")
                } else if store.commitMessage.isEmpty {
                    Button {
                        store.generateCommitMessage()
                    } label: {
                        Image(systemName: "sparkles")
                            .font(AppFonts.toolbarIcon)
                            .foregroundStyle(AppPalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 22, height: 22)
                    .padding(2)
                    .disabled(store.isRunningCommand || !hasAnyChanges)
                    .help("Generate commit message (AI)")
                    .accessibilityLabel("Generate commit message (AI)")
                }
            }

            Button {
                store.commit()
            } label: {
                Text(store.isRunningCommand ? "Committing…" : commitTitle)
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                            .fill(commitEnabled ? AppPalette.primaryButton : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                            .stroke(commitEnabled ? Color.clear : AppPalette.border, lineWidth: 1)
                    )
                    .foregroundStyle(commitEnabled ? AppPalette.primaryButtonText : AppPalette.textTertiary)
            }
            .buttonStyle(.plain)
            .disabled(!commitEnabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // Cmd+Return is gated on right-dock visibility so it doesn't fire while
        // the dock is closed or showing a different tab — this view stays mounted
        // for @State preservation (commit message draft, expanded hunks, etc.).
        .background {
            if inspectorStore.isExpanded && inspectorStore.activeTab == .changes, commitEnabled {
                Button("") { store.commit() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .hidden()
            }
        }
    }

    // MARK: - Staged Changes Section

    @ViewBuilder
    private var stagedSection: some View {
        let staged = store.statusSnapshot?.staged ?? []
        if !staged.isEmpty {
            CollapsibleSection(
                title: "Staged",
                count: staged.count,
                action: {
                    AnyView(
                        Button { store.unstageAll() } label: {
                            Image(systemName: "minus")
                                .font(AppFonts.toolbarIcon.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .help("Unstage All")
                        .accessibilityLabel("Unstage All")
                    )
                }
            ) {
                ForEach(staged) { change in
                    FileStatusRow(
                        change: change,
                        isSelected: selectedIDs.contains(change.id) || showsDiff(of: change),
                        selectedCount: selectedIDs.count,
                        actionIcon: "minus",
                        actionHelp: "Unstage",
                        onSelect: { handleClick(change) },
                        onAction: {
                            let sel = selectedChanges(in: staged)
                            if sel.count > 1 { store.unstage(paths: sel.map(\.path)) }
                            else { store.unstage(change) }
                        },
                        onDiscard: nil
                    )
                }
            }
        }
    }

    // MARK: - Changes Section (Modified + Untracked)

    @ViewBuilder
    private var changesSection: some View {
        let modified = store.statusSnapshot?.modified ?? []
        let untracked = store.statusSnapshot?.untracked ?? []
        let changes = modified + untracked

        if !changes.isEmpty {
            CollapsibleSection(
                title: "Unstaged",
                count: changes.count,
                action: {
                    AnyView(
                        HStack(spacing: 2) {
                            Button {
                                confirmationAction = .discardAll
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(AppFonts.badge.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .help("Discard All")
                            .accessibilityLabel("Discard All")

                            Button {
                                if store.statusSnapshot?.untrackedTruncated == true {
                                    confirmationAction = .stageAllBeyondList
                                } else {
                                    store.stageAll()
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(AppFonts.toolbarIcon.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .help("Stage All")
                            .accessibilityLabel("Stage All")
                        }
                    )
                }
            ) {
                ForEach(changes) { change in
                    FileStatusRow(
                        change: change,
                        isSelected: selectedIDs.contains(change.id) || showsDiff(of: change),
                        selectedCount: selectedIDs.count,
                        actionIcon: "plus",
                        actionHelp: "Stage",
                        discardable: true,
                        onSelect: { handleClick(change) },
                        onAction: {
                            let sel = selectedChanges(in: changes)
                            if sel.count > 1 { store.stage(paths: sel.map(\.path)) }
                            else { store.stage(change) }
                        },
                        onDiscard: {
                            let sel = selectedChanges(in: changes)
                            if sel.count > 1 { requestDiscard(changes: sel) }
                            else { requestDiscard(changes: [change]) }
                        }
                    )
                }
            }
        }

        if store.statusSnapshot?.untrackedTruncated == true {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                    .font(AppFonts.smallIcon)
                Text("Showing first \(GitStatusSnapshot.untrackedLimit) untracked files. Stage All still stages all of them. Consider updating .gitignore.")
                    .font(AppFonts.caption)
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 8).padding(.vertical, 4)
        }

        if !hasAnyChanges {
            // Quiet inline filler — a hero empty state here used to dwarf the
            // commit graph below and read as a second logo on the panel.
            // .quiet is text-only by design — passing a systemImage here did
            // nothing.
            EmptyStateView("Working tree is clean", density: .quiet)
                .padding(.top, 10)
        }
    }

    // MARK: - History (Git Graph)

    /// Clicking a commit expands its files (and, as the Changes selection
    /// moves to the commit, closes the diff tab); clicking one of those
    /// files opens its diff tab.
    private var historySection: some View {
        CollapsibleSection(title: "History", count: nil, action: { AnyView(EmptyView()) }) {
            if store.logEntries.isEmpty {
                EmptyStateView(
                    "No commits yet",
                    subtitle: "Make your first commit",
                    systemImage: "point.3.connected.trianglepath.dotted",
                    density: .compact
                )
                .padding(.vertical, 12)
            } else {
                GitGraphContentView(
                    entries: store.logEntries,
                    selectedHash: store.selectedCommitHash,
                    expandedFiles: store.commitFiles,
                    isLoadingFiles: store.isLoadingCommitDetail,
                    isShowingDiff: { hash, path in
                        editorStore.diffTab?.showsDiff(ofCommit: hash, path: path) ?? false
                    },
                    onSelect: { hash in
                        editorStore.closeDiff()
                        store.selectCommit(hash)
                    },
                    onSelectFile: { hash, path in
                        guard let repositoryURL = store.repositoryURL else { return }
                        editorStore.openDiff(
                            .commit(hash: hash, path: path),
                            url: repositoryURL.appendingPathComponent(path)
                        )
                    },
                    onLoadMore: { store.loadMoreLog() },
                    hasMore: store.hasMoreLog
                )
                .padding(.bottom, graphRowHeight)
            }
        }
    }

    // MARK: - Multi-select

    private var allChanges: [GitFileChange] {
        let s = store.statusSnapshot
        return (s?.staged ?? []) + (s?.modified ?? []) + (s?.untracked ?? [])
    }

    private var allChangeIDs: Set<String> {
        Set(allChanges.map(\.id))
    }

    private func handleClick(_ change: GitFileChange) {
        let modifiers = NSEvent.modifierFlags

        if modifiers.contains(.command) {
            // Cmd+Click: toggle
            if selectedIDs.contains(change.id) {
                selectedIDs.remove(change.id)
            } else {
                selectedIDs.insert(change.id)
            }
        } else if modifiers.contains(.shift), let lastID = lastClickedID {
            // Shift+Click: range select
            let items = allChanges
            if let fromIdx = items.firstIndex(where: { $0.id == lastID }),
               let toIdx = items.firstIndex(where: { $0.id == change.id }) {
                let range = min(fromIdx, toIdx)...max(fromIdx, toIdx)
                for i in range { selectedIDs.insert(items[i].id) }
            }
        } else {
            // Normal click: single select
            selectedIDs = [change.id]
        }

        lastClickedID = change.id
        store.selectChange(change)
        if let repositoryURL = store.repositoryURL {
            editorStore.openDiff(.workingTree, url: repositoryURL.appendingPathComponent(change.path))
        }
    }

    private func showsDiff(of change: GitFileChange) -> Bool {
        editorStore.diffTab?.showsDiff(of: change, selectedChange: store.selectedChange) ?? false
    }

    private func selectedChanges(in section: [GitFileChange]) -> [GitFileChange] {
        section.filter { selectedIDs.contains($0.id) }
    }

    // MARK: - Helpers

    private var hasAnyChanges: Bool {
        store.statusSnapshot?.hasAnyChanges ?? false
    }

    /// Commit stages everything first when nothing is staged.
    private var commitTitle: String {
        guard let snapshot = store.statusSnapshot else { return "Commit" }
        let count = snapshot.hasStagedChanges ? snapshot.staged.count : snapshot.changeCount
        return "Commit \(count) file\(count == 1 ? "" : "s")"
    }

    private var commitEnabled: Bool {
        !store.commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isRunningCommand
            && hasAnyChanges
    }

    private func statusBanner(text: String, color: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(AppFonts.caption).lineLimit(2)
            Spacer(minLength: 4)
            Button { onDismiss() } label: {
                Image(systemName: "xmark").font(AppFonts.tinyIcon)
            }.buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.12))
    }

    private func requestDiscard(changes: [GitFileChange]) {
        let d = changes.filter { $0.section == .modified || $0.section == .untracked }
        guard !d.isEmpty else { return }
        confirmationAction = .discardChanges(changes: d)
    }

    private var isShowingConfirmation: Binding<Bool> {
        Binding(get: { confirmationAction != nil }, set: { if !$0 { confirmationAction = nil } })
    }

    @ViewBuilder
    private func confirmationButtons(for action: GitConfirmationAction) -> some View {
        switch action {
        case .deleteBranch(let branch):
            Button("Delete", role: .destructive) { store.deleteBranch(name: branch, force: false); confirmationAction = nil }
            Button("Force Delete", role: .destructive) { store.deleteBranch(name: branch, force: true); confirmationAction = nil }
            Button("Cancel", role: .cancel) { confirmationAction = nil }
        case .discardChanges(let changes):
            Button("Discard", role: .destructive) { store.discard(changes); confirmationAction = nil }
            Button("Cancel", role: .cancel) { confirmationAction = nil }
        case .discardAll:
            Button("Discard All", role: .destructive) { store.discardAll(); confirmationAction = nil }
            Button("Cancel", role: .cancel) { confirmationAction = nil }
        case .stageAllBeyondList:
            Button("Stage All") { store.stageAll(); confirmationAction = nil }
            Button("Cancel", role: .cancel) { confirmationAction = nil }
        }
    }

    private func confirmationMessage(for action: GitConfirmationAction) -> String {
        switch action {
        case .deleteBranch(let branch): return "Delete branch `\(branch)`?"
        case .discardChanges(let changes):
            if changes.count == 1, let c = changes.first { return "Discard changes for `\(c.path)`? This cannot be undone." }
            return "Discard \(changes.count) changes? This cannot be undone."
        case .discardAll:
            // Spells out the one consequence users do not expect: clean -f -f -d
            // takes untracked nested Git repositories with it.
            return "Discard all staged, unstaged and untracked changes? Untracked nested Git repositories are deleted too. This cannot be undone."
        case .stageAllBeyondList:
            return "Stage All runs `git add -A`, which stages every untracked file in the repository — "
                + "including the ones beyond the \(GitStatusSnapshot.untrackedLimit) listed here. "
                + "Add build output to .gitignore first if you do not want it committed."
        }
    }

}

// MARK: - Git Graph Content (swim lanes + commit list)

private let graphRowHeight: CGFloat = 26
private let graphFileRowHeight: CGFloat = 25
private let graphColWidth: CGFloat = 12
/// Enough room for a selected circle (r+1) so the leftmost lane isn't
/// mid-clipped by the scroll view edge.
private let graphLeftPad: CGFloat = 10
private let graphCircleR: CGFloat = 3.5

private let laneColors = AppGraphColors.lanes

struct GraphNode {
    let hash: String
    let column: Int
    let row: Int
    let color: Color
}

struct GraphLayout {
    let nodes: [GraphNode]
    let segments: [(col: Int, row: Int, color: Color)]
    let connectors: [(fromCol: Int, fromRow: Int, toCol: Int, toRow: Int, color: Color)]
    let maxColumns: Int
}

func computeGraphLayout(entries: [GitLogEntry]) -> GraphLayout {
    guard !entries.isEmpty else {
        return GraphLayout(nodes: [], segments: [], connectors: [], maxColumns: 0)
    }

    var hashToRow: [String: Int] = [:]
    for (i, entry) in entries.enumerated() { hashToRow[entry.hash] = i }

    var lanes: [String?] = []
    var nodes: [GraphNode] = []
    var segments: [(col: Int, row: Int, color: Color)] = []
    var connectors: [(fromCol: Int, fromRow: Int, toCol: Int, toRow: Int, color: Color)] = []
    var maxColumns = 0

    for row in 0..<entries.count {
        let entry = entries[row]
        let hash = entry.hash

        var column = lanes.firstIndex(of: hash) ?? -1
        if column == -1 {
            column = lanes.firstIndex(of: nil as String?) ?? lanes.count
            if column == lanes.count { lanes.append(nil) }
            lanes[column] = hash
        }

        let color = laneColors[column % laneColors.count]
        nodes.append(GraphNode(hash: hash, column: column, row: row, color: color))

        // Collapse duplicate lanes
        for i in (column + 1)..<lanes.count {
            if lanes[i] == hash {
                connectors.append((i, row, column, row, laneColors[i % laneColors.count]))
                lanes[i] = nil
            }
        }

        if entry.parents.isEmpty {
            lanes[column] = nil
        } else {
            let firstParent = entry.parents[0]
            lanes[column] = hashToRow[firstParent] != nil ? firstParent : nil

            for p in 1..<entry.parents.count {
                let parentHash = entry.parents[p]
                guard hashToRow[parentHash] != nil else { continue }
                var parentLane = lanes.firstIndex(of: parentHash) ?? -1
                if parentLane == -1 {
                    parentLane = lanes.firstIndex(of: nil as String?) ?? lanes.count
                    if parentLane == lanes.count { lanes.append(nil) }
                    lanes[parentLane] = parentHash
                }
                if parentLane != column {
                    connectors.append((column, row, parentLane, row + 1, laneColors[parentLane % laneColors.count]))
                }
            }
        }

        while !lanes.isEmpty && lanes.last == nil { lanes.removeLast() }
        maxColumns = max(maxColumns, lanes.count, column + 1)

        if row < entries.count - 1 {
            for c in 0..<lanes.count where lanes[c] != nil {
                segments.append((c, row, laneColors[c % laneColors.count]))
            }
        }
    }

    return GraphLayout(nodes: nodes, segments: segments, connectors: connectors, maxColumns: maxColumns)
}

private struct GitGraphContentView: View {
    let entries: [GitLogEntry]
    let selectedHash: String?
    let expandedFiles: [GitFileChange]
    let isLoadingFiles: Bool
    /// Whether (commit hash, file path) is the diff tab's file.
    let isShowingDiff: (String, String) -> Bool
    let onSelect: (String) -> Void
    let onSelectFile: (String, String) -> Void
    let onLoadMore: () -> Void
    let hasMore: Bool

    @State private var layout = GraphLayout(nodes: [], segments: [], connectors: [], maxColumns: 0)

    /// Lightweight identity for detecting entries changes without requiring Equatable
    private var entriesIdentity: String {
        "\(entries.count)-\(entries.first?.hash ?? "")-\(entries.last?.hash ?? "")"
    }

    var body: some View {
        // Right pad matches left so multi-lane graphs aren't flush against the
        // message column; +2 gives the selected ring a pixel of air.
        let graphWidth = graphLeftPad
            + CGFloat(max(layout.maxColumns, 1)) * graphColWidth
            + graphLeftPad
        let selectedRow = entries.firstIndex { $0.hash == selectedHash }
        let expandedRowCount = selectedRow == nil ? 0 : (isLoadingFiles ? 1 : expandedFiles.count)
        let expandedHeight = CGFloat(expandedRowCount) * graphFileRowHeight

        HStack(alignment: .top, spacing: 0) {
            // SVG-like graph using Canvas
            Canvas { context, _ in
                func cx(_ col: Int) -> CGFloat { graphLeftPad + CGFloat(col) * graphColWidth + graphColWidth / 2 }
                func cy(_ row: Int) -> CGFloat {
                    let expansionOffset = selectedRow.map { row > $0 ? expandedHeight : 0 } ?? 0
                    return CGFloat(row) * graphRowHeight + graphRowHeight / 2 + expansionOffset
                }

                // Lane segments
                for seg in layout.segments {
                    var path = Path()
                    path.move(to: CGPoint(x: cx(seg.col), y: cy(seg.row)))
                    path.addLine(to: CGPoint(x: cx(seg.col), y: cy(seg.row + 1)))
                    context.stroke(path, with: .color(seg.color.opacity(0.7)), lineWidth: 1.5)
                }

                // Connectors
                for conn in layout.connectors {
                    let x1 = cx(conn.fromCol), y1 = cy(conn.fromRow)
                    let x2 = cx(conn.toCol), y2 = cy(conn.toRow)
                    var path = Path()
                    path.move(to: CGPoint(x: x1, y: y1))
                    if conn.fromRow == conn.toRow {
                        let belowY = y1 + graphRowHeight / 2
                        path.addQuadCurve(to: CGPoint(x: x2, y: y2), control: CGPoint(x: x1, y: belowY))
                    } else {
                        let midY = (y1 + y2) / 2
                        path.addCurve(to: CGPoint(x: x2, y: y2),
                                       control1: CGPoint(x: x1, y: midY),
                                       control2: CGPoint(x: x2, y: midY))
                    }
                    context.stroke(path, with: .color(conn.color.opacity(0.7)), lineWidth: 1.5)
                }

                // Commit circles
                for node in layout.nodes {
                    let isSelected = node.hash == selectedHash
                    let r = isSelected ? graphCircleR + 1 : graphCircleR
                    let rect = CGRect(x: cx(node.column) - r, y: cy(node.row) - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(node.color))
                    if isSelected {
                        context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1.5)
                    }
                }
            }
            .frame(
                width: graphWidth,
                height: CGFloat(entries.count) * graphRowHeight + expandedHeight
            )
            .fixedSize(horizontal: true, vertical: false)

            // Commit list — min width so HSplit crushing can't hide the message.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    let isSelected = entry.hash == selectedHash
                    VStack(alignment: .leading, spacing: 0) {
                        CommitRow(entry: entry, isSelected: isSelected)
                            .onTapGesture { onSelect(entry.hash) }

                        if isSelected, isLoadingFiles {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Loading changed files…")
                                    .font(AppFonts.caption)
                                    .foregroundStyle(AppPalette.textTertiary)
                            }
                            .padding(.leading, 10)
                            .frame(height: graphFileRowHeight)
                        } else if isSelected {
                            ForEach(expandedFiles) { change in
                                CommitChangedFileRow(
                                    change: change,
                                    isShowingDiff: isShowingDiff(entry.hash, change.path)
                                ) {
                                    onSelectFile(entry.hash, change.path)
                                }
                            }
                        }
                    }
                }

                if hasMore {
                    Text("Loading more...")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppPalette.textTertiary)
                        .frame(height: graphRowHeight)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .onAppear { onLoadMore() }
                }
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 2)
        .onAppear {
            layout = computeGraphLayout(entries: entries)
        }
        .onChange(of: entriesIdentity) { _, _ in
            layout = computeGraphLayout(entries: entries)
        }
    }
}

private struct CommitRow: View {
    let entry: GitLogEntry
    let isSelected: Bool

    @State private var hovering = false
    private static let iso8601 = ISO8601DateFormatter()

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isSelected ? "chevron.down" : "chevron.right")
                .font(AppFonts.tinyIcon.weight(.bold))
                .foregroundStyle(AppPalette.textTertiary)
                .frame(width: 9)

            // At most one badge so the commit message isn't crushed in a
            // narrow dock column (was rendering 2–3 truncated pills).
            if let badge = primaryBadge {
                Text(badge.label)
                    .font(AppFonts.badge)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(badge.color.opacity(0.15))
                    .foregroundStyle(badge.color)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .layoutPriority(1)
                    .help(badge.fullLabel)
            }

            Text(entry.message)
                .font(AppFonts.secondaryLabel)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(0)

            Text(relativeDate)
                .font(AppFonts.caption)
                .foregroundStyle(AppPalette.textTertiary)
                .monospacedDigit()
                .frame(minWidth: 28, alignment: .trailing)
                .layoutPriority(2)
        }
        .padding(.horizontal, 6)
        .frame(height: graphRowHeight)
        .selectableRowChrome(isSelected: isSelected, isHovering: hovering, accentBarHeight: 11)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(entry.message)
        .contextMenu {
            Button("Copy Commit ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.hash, forType: .string)
            }
        }
    }

    private struct RefBadge {
        let label: String
        let fullLabel: String
        let color: Color
    }

    /// Prefer HEAD branch, then a local branch, then a tag — never dump every ref.
    private var primaryBadge: RefBadge? {
        let refs = entry.refs
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        if let head = refs.first(where: { $0.hasPrefix("HEAD -> ") }) {
            let name = String(head.dropFirst(8))
            return RefBadge(label: abbreviatedBranch(name), fullLabel: name, color: Color(nsColor: .systemGreen))
        }
        if refs.contains("HEAD") {
            return RefBadge(label: "HEAD", fullLabel: "HEAD", color: Color(nsColor: .systemGreen))
        }
        if let local = refs.first(where: { !$0.contains("/") && !$0.hasPrefix("tag: ") }) {
            return RefBadge(label: abbreviatedBranch(local), fullLabel: local, color: Color(nsColor: .systemBlue))
        }
        if let tag = refs.first(where: { $0.hasPrefix("tag: ") }) {
            let name = String(tag.dropFirst(5))
            return RefBadge(label: abbreviatedBranch(name), fullLabel: name, color: Color(nsColor: .systemYellow))
        }
        return nil
    }

    private func abbreviatedBranch(_ name: String) -> String {
        // Keep short names intact; long ones like "sanvibyfish/v2-2" → "v2-2".
        if name.count <= 12 { return name }
        if let slash = name.lastIndex(of: "/") {
            let tail = String(name[name.index(after: slash)...])
            if !tail.isEmpty, tail.count <= 14 { return tail }
        }
        return String(name.prefix(11)) + "…"
    }

    private var relativeDate: String {
        guard let date = Self.iso8601.date(from: entry.date) else { return "" }
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return "now" }
        if diff < 3600 { return "\(diff / 60)m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        if diff < 604800 { return "\(diff / 86400)d" }
        if diff < 2592000 { return "\(diff / 604800)w" }
        if diff < 31536000 { return "\(diff / 2592000)mo" }
        return "\(diff / 31536000)y"
    }
}

private struct CommitChangedFileRow: View {
    let change: GitFileChange
    let isShowingDiff: Bool
    let onSelect: () -> Void
    @State private var hovering = false

    private var fileName: String {
        URL(fileURLWithPath: change.path).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(String(change.indexStatus))
                .font(AppFonts.diffCode.weight(.medium))
                .foregroundStyle(statusColor)
                .frame(width: 12)

            Text(fileName)
                .font(AppFonts.secondaryLabel)
                .foregroundStyle(isShowingDiff ? AppPalette.textPrimary : AppPalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: graphFileRowHeight)
        .background(isShowingDiff ? AppPalette.selected : (hovering ? AppPalette.surface.opacity(0.65) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onSelect() }
        .help(change.path)
    }

    private var statusColor: Color {
        switch change.indexStatus {
        case "M": return Color(nsColor: .systemYellow)
        case "A": return Color(nsColor: .systemGreen)
        case "D": return Color(nsColor: .systemRed)
        case "R": return Color(nsColor: .systemPurple)
        default: return AppPalette.textSecondary
        }
    }
}

// MARK: - Collapsible Section

private struct CollapsibleSection<Content: View>: View {
    let title: String
    let count: Int?
    let action: () -> AnyView
    @ViewBuilder let content: () -> Content
    @State private var isExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(AppFonts.tinyIcon.weight(.bold))
                            .foregroundStyle(AppPalette.textTertiary)
                            .frame(width: 10)
                        SectionTitle(title)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                action()
                    .foregroundStyle(AppPalette.textSecondary)

                if let count {
                    Text("\(count)")
                        .font(AppFonts.badge)
                        .foregroundStyle(AppPalette.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AppPalette.surface))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if isExpanded {
                content()
                    .padding(.bottom, 2)
            }
        }
    }
}

// MARK: - File Status Row

private struct FileStatusRow: View {
    let change: GitFileChange
    let isSelected: Bool
    var selectedCount: Int = 0
    var actionIcon: String
    var actionHelp: String
    var discardable: Bool = false
    let onSelect: () -> Void
    var onAction: (() -> Void)?
    var onDiscard: (() -> Void)?
    @State private var hovering = false

    private var isBatch: Bool { isSelected && selectedCount > 1 }

    private var fileName: String { change.path.split(separator: "/").last.map(String.init) ?? change.path }
    private var dirPath: String {
        guard change.path.contains("/") else { return "" }
        return String(change.path.prefix(upTo: change.path.lastIndex(of: "/")!))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(statusLetter)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(statusColor)
                .frame(width: 12, alignment: .center)

            HStack(spacing: 0) {
                Text(fileName)
                    .font(AppFonts.secondaryLabel)
                    .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textSecondary)
                    .lineLimit(1)
                if !dirPath.isEmpty {
                    Text("  \(dirPath)")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppPalette.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hovering {
                if discardable, let onDiscard {
                    Image(systemName: "arrow.uturn.backward")
                        .font(AppFonts.smallIcon)
                        .foregroundStyle(AppPalette.textSecondary)
                        .onTapGesture { onDiscard() }
                        .help("Discard")
                }
                if let onAction {
                    Image(systemName: actionIcon)
                        .font(AppFonts.toolbarIcon.weight(.semibold))
                        .foregroundStyle(AppPalette.textSecondary)
                        .onTapGesture { onAction() }
                        .help(actionHelp)
                }
            }

        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .selectableRowChrome(isSelected: isSelected, isHovering: hovering)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 1) { onSelect() }
        .contextMenu {
            if let onAction {
                let label = change.section == .staged
                    ? (isBatch ? "Unstage \(selectedCount) Files" : "Unstage")
                    : (isBatch ? "Stage \(selectedCount) Files" : "Stage")
                Button(label) { onAction() }
            }
            if discardable, let onDiscard {
                Button(isBatch ? "Discard \(selectedCount) Files" : "Discard Changes") { onDiscard() }
            }
            Divider()
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(change.path, forType: .string)
            }
        }
    }

    private var statusLetter: String {
        switch change.section {
        case .staged: return String(change.indexStatus)
        case .modified: return String(change.workTreeStatus)
        case .untracked: return "U"
        }
    }

    private var statusColor: Color {
        switch statusLetter {
        case "M": return AppPalette.modified
        case "A", "U": return AppPalette.added
        case "D": return AppPalette.deleted
        case "R": return Color(nsColor: .systemPurple)
        default: return AppPalette.textSecondary
        }
    }
}

private enum GitConfirmationAction {
    case deleteBranch(branch: String)
    case discardChanges(changes: [GitFileChange])
    case discardAll
    /// Only raised while the untracked list is truncated: `git add -A` reaches
    /// every untracked file, so the list on screen understates what is about to
    /// be staged.
    case stageAllBeyondList
}
