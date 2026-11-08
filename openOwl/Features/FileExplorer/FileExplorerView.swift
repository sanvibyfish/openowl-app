import AppKit
import SwiftUI

// MARK: - FileExplorerView

/// Files inspector (REQ-011): the file tree only. Files open as tabs in the
/// main card through `EditorStore`, which also owns their state.
struct FileExplorerView: View {
    @Environment(FileExplorerStore.self) private var store
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(InspectorStore.self) private var inspectorStore
    @Environment(EditorStore.self) private var editorStore

    var body: some View {
        VStack(spacing: 0) {
            header

            FileErrorBanner()

            if store.rootNodes.isEmpty {
                Spacer()
                EmptyStateView(
                    "No files",
                    subtitle: "Open a project to browse files",
                    systemImage: "folder",
                    density: .compact
                )
                Spacer()
            } else {
                OutlineTreeView(
                    onSelectFile: { node in
                        store.selectNode(node.id)
                        guard !node.isDirectory else { return }
                        editorStore.open(node.url, preview: true)
                    },
                    onOpenFile: { node in
                        editorStore.open(node.url, preview: false, focusEditor: true)
                    },
                    onStage: { node in stageFile(node) },
                    onDiscard: { node in discardFile(node) },
                    onOpenDiff: { node in openDiff(node) },
                    onDelete: { urls in editorStore.deleteNodes(urls) },
                    onRename: { node, newName in
                        if let move = store.renameNode(
                            node,
                            to: newName,
                            approveMove: { editorStore.approveMoves([$0]) }
                        ) {
                            editorStore.migrateEditorState(for: move)
                        }
                    },
                    onCopy: { urls in store.copyFiles(urls) },
                    onCut: { urls in store.cutFiles(urls) },
                    onPaste: { targetDir in
                        for move in store.pasteFiles(
                            into: targetDir,
                            approveMoves: editorStore.approveMoves
                        ) {
                            editorStore.migrateEditorState(for: move)
                        }
                    },
                    onCopyPath: { url in store.copyPath(url) },
                    onDropFiles: { targetDir, sourceURLs in
                        let fm = FileManager.default
                        var failures: [String] = []
                        for url in sourceURLs {
                            let dest = targetDir.appendingPathComponent(url.lastPathComponent)
                            do {
                                try fm.copyItem(at: url, to: dest)
                            } catch {
                                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                            }
                        }
                        if !failures.isEmpty {
                            store.errorMessage = failures.joined(separator: "；")
                        }
                        store.refreshNow()
                    },
                    onExpandDirectory: { path in store.expandDirectory(path) }
                )
            }
        }
        // Semantic palette, not .regularMaterial — the blurred material read as
        // a foreign slab against the panel's flat card surface.
        .background(AppPalette.base)
    }

    // MARK: - Header

    /// "Files", the folder being browsed, the ⌘P hint (also a button) and refresh.
    private var header: some View {
        HStack(spacing: 8) {
            Text("Files")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.textPrimary)

            if let projectURL = store.projectURL {
                Text(projectURL.lastPathComponent)
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(projectURL.path)
            }

            Spacer(minLength: 8)

            Button { store.presentQuickOpen() } label: {
                KeyHint(keys: "⌘P", label: nil)
            }
            .buttonStyle(.plain)
            .help("Quick Open (⌘P)")
            .accessibilityLabel("Quick Open (⌘P)")
            .disabled(store.rootNodes.isEmpty)

            SidebarIconButton(systemImage: "arrow.clockwise", help: "Refresh") {
                store.refreshNow()
            }
            .disabled(store.isRefreshing)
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

    // MARK: - Git Actions

    private func stageFile(_ node: FileExplorerNode) {
        guard node.gitState != nil else { return }
        gitStore.stage(paths: [store.relativePath(for: node)])
    }

    private func discardFile(_ node: FileExplorerNode) {
        guard node.gitState != nil else { return }
        gitStore.discardByPath(store.relativePath(for: node))
    }

    private func openDiff(_ node: FileExplorerNode) {
        guard !node.isDirectory else { return }
        gitStore.openDiff(
            forFileURL: node.url,
            repositoryCandidateURL: store.projectURL ?? node.url.deletingLastPathComponent()
        ) { fileURL in
            editorStore.openDiff(.workingTree, url: fileURL)
        }
        inspectorStore.expand(tab: .changes)
    }
}

// MARK: - Error Banner

/// Open / reload / save / file-operation errors (`FileExplorerStore.errorMessage`).
/// Rendered by both the Files inspector and the editor card: the editor is
/// where saves fail, and it is often on screen with the inspector closed.
struct FileErrorBanner: View {
    @Environment(FileExplorerStore.self) private var store

    var body: some View {
        if let errorMessage = store.errorMessage {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(AppFonts.toolbarIcon)
                Text(errorMessage).font(AppFonts.caption)
                Spacer()
                Button { store.errorMessage = nil } label: {
                    Image(systemName: "xmark").font(AppFonts.tinyIcon)
                }.buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(.red)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.red.opacity(0.12))
        }
    }
}
