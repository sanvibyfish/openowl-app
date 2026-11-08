import Testing
import Foundation
import AppKit
@testable import openOwl

/// Tests for the silent-failure fixes in FileExplorerStore:
/// - classifyGitState / mergeGitState correctness (used in loadGitStatus)
/// - GitContext.empty is a safe fallback
/// - sortEntries handles empty input
@Suite("FileExplorer Error Handling")
struct FileExplorerErrorHandlingTests {

    // MARK: - GitContext.empty as safe fallback

    @Test func gitContextEmpty_hasNoEntries() {
        let ctx = FileExplorerStore.GitContext.empty
        #expect(ctx.statusByAbsolutePath.isEmpty)
        #expect(ctx.ignoredExactPaths.isEmpty)
        #expect(ctx.ignoredDirectoryPrefixes.isEmpty)
    }

    @Test func isGitIgnored_emptyContext_returnsFalse() {
        // When git status fails and context falls back to .empty,
        // no file should appear gitignored.
        let ctx = FileExplorerStore.GitContext.empty
        #expect(!FileExplorerStore.isGitIgnored(path: "/project/node_modules/foo.js", gitContext: ctx))
        #expect(!FileExplorerStore.isGitIgnored(path: "/project/.build/debug", gitContext: ctx))
    }

    // MARK: - classifyGitState

    @Test func classifyGitState_staged_added() {
        let change = GitFileChange(path: "src/new.swift", indexStatus: "A", workTreeStatus: " ", section: .staged)
        #expect(FileExplorerStore.classifyGitState(for: change) == .added)
    }

    @Test func classifyGitState_unstaged_modified() {
        let change = GitFileChange(path: "src/old.swift", indexStatus: " ", workTreeStatus: "M", section: .modified)
        #expect(FileExplorerStore.classifyGitState(for: change) == .modified)
    }

    @Test func classifyGitState_staged_deleted() {
        let change = GitFileChange(path: "src/gone.swift", indexStatus: "D", workTreeStatus: " ", section: .staged)
        #expect(FileExplorerStore.classifyGitState(for: change) == .deleted)
    }

    @Test func classifyGitState_untracked_mapsToAdded() {
        // "??" from git status (untracked section) maps to .added in the UI
        let change = GitFileChange(path: "src/new.swift", indexStatus: "?", workTreeStatus: "?", section: .untracked)
        #expect(FileExplorerStore.classifyGitState(for: change) == .added)
    }

    @Test func classifyGitState_renamed() {
        let change = GitFileChange(path: "src/new.swift", indexStatus: "R", workTreeStatus: " ", section: .staged)
        #expect(FileExplorerStore.classifyGitState(for: change) == .renamed)
    }

    // MARK: - mergeGitState priority

    @Test func mergeGitState_nilExisting_returnsNew() {
        #expect(FileExplorerStore.mergeGitState(nil, .modified) == .modified)
    }

    @Test func mergeGitState_deleted_winsOver_modified() {
        // deleted has higher priority than modified
        #expect(FileExplorerStore.mergeGitState(.modified, .deleted) == .deleted)
        #expect(FileExplorerStore.mergeGitState(.deleted, .modified) == .deleted)
    }

    @Test func mergeGitState_conflicted_winsOver_deleted() {
        // conflicted has the highest priority
        #expect(FileExplorerStore.mergeGitState(.deleted, .conflicted) == .conflicted)
    }

    // MARK: - sortEntries

    @Test func sortEntries_emptyInput_returnsEmpty() {
        let result = FileExplorerStore.sortEntries([])
        #expect(result.isEmpty)
    }

    /// sortEntries must place directories before files even when the directory name
    /// sorts AFTER the file name alphabetically (z-dir > a-file.txt).
    /// Using conflicting names ensures a purely-alphabetical comparator would fail.
    @Test func sortEntries_directoriesBeforeFiles() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("a-file.txt")  // alphabetically first
        let dirURL  = tmp.appendingPathComponent("z-dir")       // alphabetically last
        try "x".write(to: fileURL, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        // Pass file first to prove sorting, not insertion order
        let sorted = FileExplorerStore.sortEntries([fileURL, dirURL])

        // Directory must win even though "z-dir" > "a-file.txt" alphabetically
        #expect(sorted.first?.lastPathComponent == "z-dir")
        #expect(sorted.last?.lastPathComponent  == "a-file.txt")
    }

    @Test func sortEntries_alphabeticalWithinFiles() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        for name in ["c.txt", "a.txt", "b.txt"] {
            try "x".write(to: tmp.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let urls = ["c.txt", "a.txt", "b.txt"].map { tmp.appendingPathComponent($0) }
        let sorted = FileExplorerStore.sortEntries(urls)

        #expect(sorted.map { $0.lastPathComponent } == ["a.txt", "b.txt", "c.txt"])
    }

    @Test func sortEntries_alphabeticalWithinDirectories() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        for name in ["src", "lib", "bin"] {
            try FileManager.default.createDirectory(
                at: tmp.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let urls = ["src", "lib", "bin"].map { tmp.appendingPathComponent($0) }
        let sorted = FileExplorerStore.sortEntries(urls)

        #expect(sorted.map { $0.lastPathComponent } == ["bin", "lib", "src"])
    }

    // MARK: - compactDirectoryPrefixes

    @Test func compactDirectoryPrefixes_removesRedundantChildren() {
        // /project/node_modules/foo should be subsumed by /project/node_modules
        let result = FileExplorerStore.compactDirectoryPrefixes([
            "/project/node_modules",
            "/project/node_modules/lodash",
            "/project/.build"
        ])
        #expect(result.contains("/project/node_modules"))
        #expect(result.contains("/project/.build"))
        #expect(!result.contains("/project/node_modules/lodash"))
    }

    @Test func compactDirectoryPrefixes_noOverlap_returnsAll() {
        let input = ["/a/foo", "/b/bar", "/c/baz"]
        let result = FileExplorerStore.compactDirectoryPrefixes(input)
        #expect(Set(result) == Set(input))
    }

    @Test @MainActor func renameNode_rejectedEditorMoveDoesNotTouchDisk() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-rename-preflight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("source.swift")
        let destinationURL = directory.appendingPathComponent("target.swift")
        try "buffer".write(to: sourceURL, atomically: true, encoding: .utf8)
        let node = FileExplorerNode(
            id: sourceURL.path,
            url: sourceURL,
            name: sourceURL.lastPathComponent,
            isDirectory: false,
            gitState: nil,
            children: nil
        )

        let result = FileExplorerStore().renameNode(
            node,
            to: destinationURL.lastPathComponent,
            approveMove: { _ in false }
        )

        #expect(result == nil)
        #expect(FileManager.default.fileExists(atPath: sourceURL.path))
        #expect(!FileManager.default.fileExists(atPath: destinationURL.path))
    }

    @Test @MainActor func cutPaste_partialFailureKeepsOnlyFailedURLsPendingForMove() throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-partial-cut-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = baseURL.appendingPathComponent("source", isDirectory: true)
        let targetDirectory = baseURL.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        defer {
            NSPasteboard.general.clearContents()
            UserDefaults.standard.removeObject(forKey: "openowl.fileCutPending")
            try? FileManager.default.removeItem(at: baseURL)
        }

        let successfulSource = sourceDirectory.appendingPathComponent("a.swift")
        let failedSource = sourceDirectory.appendingPathComponent("b.swift")
        let blockingDestination = targetDirectory.appendingPathComponent("b.swift")
        try "a".write(to: successfulSource, atomically: true, encoding: .utf8)
        try "b".write(to: failedSource, atomically: true, encoding: .utf8)
        try "existing".write(to: blockingDestination, atomically: true, encoding: .utf8)

        let store = FileExplorerStore()
        store.cutFiles([successfulSource, failedSource])
        let firstMoves = store.pasteFiles(into: targetDirectory)

        #expect(firstMoves == [FileExplorerURLMove(
            source: successfulSource,
            destination: targetDirectory.appendingPathComponent("a.swift")
        )])
        #expect(UserDefaults.standard.bool(forKey: "openowl.fileCutPending"))
        let remaining = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        #expect(remaining == [failedSource])

        try FileManager.default.removeItem(at: blockingDestination)
        let retryMoves = store.pasteFiles(into: targetDirectory)

        #expect(retryMoves == [FileExplorerURLMove(
            source: failedSource,
            destination: blockingDestination
        )])
        #expect(!UserDefaults.standard.bool(forKey: "openowl.fileCutPending"))
        #expect(!FileManager.default.fileExists(atPath: failedSource.path))
        #expect(FileManager.default.fileExists(atPath: blockingDestination.path))
    }

    @Test func pruningNodes_removesDeletedDirectoryDescendants() throws {
        let rootURL = URL(fileURLWithPath: "/project")
        let sourceURL = rootURL.appendingPathComponent("src")
        let childURL = sourceURL.appendingPathComponent("a.swift")
        let keepURL = rootURL.appendingPathComponent("README.md")
        let nodes = [
            FileExplorerNode(
                id: sourceURL.path,
                url: sourceURL,
                name: "src",
                isDirectory: true,
                gitState: nil,
                children: [
                    FileExplorerNode(
                        id: childURL.path,
                        url: childURL,
                        name: "a.swift",
                        isDirectory: false,
                        gitState: nil,
                        children: nil
                    )
                ]
            ),
            FileExplorerNode(
                id: keepURL.path,
                url: keepURL,
                name: "README.md",
                isDirectory: false,
                gitState: nil,
                children: nil
            )
        ]

        let pruned = FileExplorerStore.pruningNodes(nodes, deleting: [sourceURL])

        #expect(pruned.map(\.url) == [keepURL])
        #expect(FileExplorerStore.isURL(childURL, coveredByAny: [sourceURL]))
    }

    @Test @MainActor func unsavedTabNames_aggregatesEditorsIndependently() {
        let store = FileExplorerStore()
        let editorA = UUID()
        let editorB = UUID()

        store.publishUnsavedTabNames(["b.swift"], for: editorA)
        store.publishUnsavedTabNames(["a.swift"], for: editorB)
        #expect(store.unsavedTabNames == ["a.swift", "b.swift"])

        store.removeUnsavedTabNames(for: editorA)
        #expect(store.unsavedTabNames == ["a.swift"])

        store.publishUnsavedTabNames([], for: editorB)
        #expect(store.unsavedTabNames.isEmpty)
    }

    @Test @MainActor func switchingToUncachedProjectClearsPreviousQuickOpenFiles() async throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-file-switch-\(UUID().uuidString)", isDirectory: true)
        let firstProjectURL = baseURL.appendingPathComponent("first", isDirectory: true)
        let secondProjectURL = baseURL.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: firstProjectURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondProjectURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }

        try "old project\n".write(
            to: firstProjectURL.appendingPathComponent("old-project.swift"),
            atomically: true,
            encoding: .utf8
        )

        let store = FileExplorerStore()
        store.setProject(firstProjectURL)
        for _ in 0..<100 where store.quickOpenMatches.isEmpty {
            store.updateQuickOpenResults()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.quickOpenMatches.map(\.node.name) == ["old-project.swift"])

        store.setProject(secondProjectURL)
        store.updateQuickOpenResults()

        #expect(store.quickOpenMatches.isEmpty)
    }

    @Test @MainActor func presentQuickOpen_showsPanelBeforeIndexIsReady() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-quickopen-cold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "x\n".write(
            to: root.appendingPathComponent("cold.swift"),
            atomically: true,
            encoding: .utf8
        )

        let store = FileExplorerStore()
        // Regression: ⌘P before the Files tab was ever visited used to bail out
        // because the asynchronous index was still empty, so the panel never
        // appeared. It must present immediately and fill in when the scan lands.
        store.presentQuickOpen(projectURL: root)
        #expect(store.isQuickOpenPresented)

        for _ in 0..<300 where store.quickOpenMatches.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.quickOpenMatches.map(\.node.name) == ["cold.swift"])

        store.dismissQuickOpen()
        for _ in 0..<50 where store.isQuickOpenPresented {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!store.isQuickOpenPresented)
    }

    @Test @MainActor func presentQuickOpen_retargetsToRequestedProject() async throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-quickopen-retarget-\(UUID().uuidString)", isDirectory: true)
        let firstURL = baseURL.appendingPathComponent("first", isDirectory: true)
        let secondURL = baseURL.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: firstURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }
        try "a\n".write(to: firstURL.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        try "b\n".write(to: secondURL.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)

        let store = FileExplorerStore()
        store.setProject(firstURL)
        for _ in 0..<300 where store.quickOpenMatches.isEmpty {
            store.updateQuickOpenResults()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.quickOpenMatches.map(\.node.name) == ["a.swift"])

        // Files tab was never opened for the second project — ⌘P must not
        // answer with the first project's index.
        store.presentQuickOpen(projectURL: secondURL)
        #expect(store.isQuickOpenPresented)
        for _ in 0..<300 where store.quickOpenMatches.map(\.node.name) != ["b.swift"] {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.quickOpenMatches.map(\.node.name) == ["b.swift"])
    }
}
