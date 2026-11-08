import Testing
import Foundation
import AppKit
@testable import openOwl

/// EditorStore (REQ-011): preview / pin rules, closing dirty tabs, disk
/// conflicts, session restore and the context-change approver — plus the
/// editor's persistence and read / mutation policies, which moved here from
/// FileExplorerErrorHandlingTests together with the code.
@Suite("EditorStore")
struct EditorStoreTests {

    // MARK: - File editor session persistence

    @Test func fileEditorSessionPersistence_roundTripsPerProject() throws {
        let defaults = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }

        let projectA = URL(fileURLWithPath: "/Users/openowl-project-a")
        let projectB = URL(fileURLWithPath: "/Users/openowl-project-b")
        let session = FileEditorSession(
            openFilePaths: ["/Users/openowl-project-a/a.swift", "/Users/openowl-project-a/b.swift"],
            activeFilePath: "/Users/openowl-project-a/b.swift"
        )

        FileEditorSessionPersistence.save(
            session,
            forProjectKey: FileEditorSessionPersistence.projectKey(for: projectA),
            defaults: defaults
        )

        #expect(FileEditorSessionPersistence.load(
            forProjectKey: FileEditorSessionPersistence.projectKey(for: projectA),
            defaults: defaults
        ) == FileEditorSessionPersistence.normalize(session))
        #expect(FileEditorSessionPersistence.load(
            forProjectKey: FileEditorSessionPersistence.projectKey(for: projectB),
            defaults: defaults
        ) == nil)
    }

    @Test func fileEditorSessionPersistence_emptySessionClearsProject() throws {
        let defaults = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }

        let project = URL(fileURLWithPath: "/Users/openowl-project")
        let projectKey = FileEditorSessionPersistence.projectKey(for: project)
        FileEditorSessionPersistence.save(
            FileEditorSession(openFilePaths: ["/Users/openowl-project/a.swift"], activeFilePath: nil),
            forProjectKey: projectKey,
            defaults: defaults
        )
        FileEditorSessionPersistence.save(
            FileEditorSession(openFilePaths: [], activeFilePath: nil),
            forProjectKey: projectKey,
            defaults: defaults
        )

        #expect(FileEditorSessionPersistence.load(forProjectKey: projectKey, defaults: defaults) == nil)
    }

    @Test func fileEditorSessionPersistence_normalizeDedupesAndRepairsActivePath() {
        let normalized = FileEditorSessionPersistence.normalize(
            FileEditorSession(
                openFilePaths: ["/tmp/openowl-project/a.swift", "/tmp/openowl-project/a.swift"],
                activeFilePath: "/tmp/openowl-project/missing.swift"
            )
        )

        #expect(normalized.openFilePaths == [
            URL(fileURLWithPath: "/tmp/openowl-project/a.swift").standardizedFileURL.path
        ])
        #expect(normalized.activeFilePath == URL(
            fileURLWithPath: "/tmp/openowl-project/a.swift"
        ).standardizedFileURL.path)
    }

    @Test func fileEditorDiskSignature_changesWhenFileChanges() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-signature-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("a.swift")
        try "a".write(to: fileURL, atomically: true, encoding: .utf8)
        let first = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        try "ab".write(to: fileURL, atomically: true, encoding: .utf8)
        let second = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        #expect(first != second)
    }

    @Test func fileEditorDiskSignature_changesForSameSizeAtomicReplacement() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-signature-replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("a.swift")
        let replacementURL = tmp.appendingPathComponent("replacement.swift")
        try "aa".write(to: fileURL, atomically: false, encoding: .utf8)
        let first = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        try "bb".write(to: replacementURL, atomically: false, encoding: .utf8)
        _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: replacementURL)
        let second = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        #expect(first.fileSize == second.fileSize)
        #expect(first.fileIdentifier != nil)
        #expect(second.fileIdentifier != nil)
        #expect(first.fileIdentifier != second.fileIdentifier)
    }

    /// An in-app save changes the disk signature just as much as an external
    /// edit does, because `write(atomically:)` replaces the inode. Anything that
    /// wants to distinguish "the user saved" from "the file changed underneath
    /// us" therefore cannot key off the signature — keying the editor's SwiftUI
    /// identity on it rebuilt the editor on every ⌘S and dropped the undo stack.
    @Test func fileEditorDiskSignature_changesForOwnAtomicSaveOfSameLengthContent() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-signature-own-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fileURL = tmp.appendingPathComponent("a.swift")
        try "aa".write(to: fileURL, atomically: true, encoding: .utf8)
        let beforeSave = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        // Same call `saveCurrentTab` / `saveAllDirtyTabs` make.
        try "bb".write(to: fileURL, atomically: true, encoding: .utf8)
        let afterSave = try #require(FileEditorDiskSignatureProvider.signature(for: fileURL))

        #expect(beforeSave.fileSize == afterSave.fileSize)
        #expect(beforeSave != afterSave)
    }

    @Test func fileEditorReloadCommitPolicy_rejectsDirtyTabAfterReadStarted() {
        let requestID = UUID()
        let generation = UUID()
        let signature = FileEditorDiskSignature(
            modifiedAt: Date(timeIntervalSince1970: 1),
            fileSize: 10,
            fileIdentifier: 1
        )
        let request = FileEditorReadRequest(
            id: requestID,
            sessionGeneration: generation,
            signature: signature
        )
        #expect(FileEditorReloadCommitPolicy.shouldCommit(
            isTabOpen: true,
            isDirty: false,
            request: request,
            currentRequestID: requestID,
            currentSessionGeneration: generation,
            currentDiskSignature: signature
        ))
        #expect(!FileEditorReloadCommitPolicy.shouldCommit(
            isTabOpen: true,
            isDirty: true,
            request: request,
            currentRequestID: requestID,
            currentSessionGeneration: generation,
            currentDiskSignature: signature
        ))
    }

    @Test func fileEditorReadCommitPolicy_newSameURLRequestSupersedesOldRequest() {
        let oldRequestID = UUID()
        let newRequestID = UUID()
        let generation = UUID()
        let signature = FileEditorDiskSignature(
            modifiedAt: Date(timeIntervalSince1970: 1),
            fileSize: 10,
            fileIdentifier: 1
        )
        let oldRequest = FileEditorReadRequest(
            id: oldRequestID,
            sessionGeneration: generation,
            signature: signature
        )

        #expect(!FileEditorReloadCommitPolicy.shouldCommit(
            isTabOpen: true,
            isDirty: false,
            request: oldRequest,
            currentRequestID: newRequestID,
            currentSessionGeneration: generation,
            currentDiskSignature: signature
        ))
    }

    @Test func fileEditorReloadCommitPolicy_rejectsChangedDiskSignature() {
        let requestID = UUID()
        let generation = UUID()
        let readSignature = FileEditorDiskSignature(
            modifiedAt: Date(timeIntervalSince1970: 1),
            fileSize: 10,
            fileIdentifier: 1
        )
        let newerSignature = FileEditorDiskSignature(
            modifiedAt: Date(timeIntervalSince1970: 2),
            fileSize: 10,
            fileIdentifier: 2
        )
        let request = FileEditorReadRequest(
            id: requestID,
            sessionGeneration: generation,
            signature: readSignature
        )

        #expect(!FileEditorReloadCommitPolicy.shouldCommit(
            isTabOpen: true,
            isDirty: false,
            request: request,
            currentRequestID: requestID,
            currentSessionGeneration: generation,
            currentDiskSignature: newerSignature
        ))
        #expect(FileEditorReloadCommitPolicy.shouldRetry(
            isTabOpen: true,
            isDirty: false,
            request: request,
            currentRequestID: requestID,
            currentSessionGeneration: generation,
            currentDiskSignature: newerSignature
        ))
    }

    @Test func fileEditorReadCommitPolicy_rejectsRequestFromPreviousProjectGeneration() {
        let requestID = UUID()
        let oldGeneration = UUID()
        let signature = FileEditorDiskSignature(
            modifiedAt: Date(timeIntervalSince1970: 1),
            fileSize: 10,
            fileIdentifier: 1
        )
        let request = FileEditorReadRequest(
            id: requestID,
            sessionGeneration: oldGeneration,
            signature: signature
        )

        #expect(!FileEditorReloadCommitPolicy.shouldCommit(
            isTabOpen: true,
            isDirty: false,
            request: request,
            currentRequestID: requestID,
            currentSessionGeneration: UUID(),
            currentDiskSignature: signature
        ))
    }

    @Test func fileEditorAutomaticReadPolicy_enforcesTextAndImageCaps() {
        #expect(FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: 49,
            isImage: false,
            hugeFileThreshold: 50,
            imageMaxBytes: 25
        ))
        #expect(!FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: 50,
            isImage: false,
            hugeFileThreshold: 50,
            imageMaxBytes: 25
        ))
        #expect(FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: 25,
            isImage: true,
            hugeFileThreshold: 50,
            imageMaxBytes: 25
        ))
        #expect(!FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: 26,
            isImage: true,
            hugeFileThreshold: 50,
            imageMaxBytes: 25
        ))
    }

    @Test func fileEditorURLMutation_remapsFileAndDirectoryDescendantState() throws {
        let sourceFile = URL(fileURLWithPath: "/project/src/old.swift")
        let destinationFile = URL(fileURLWithPath: "/project/src/new.swift")
        #expect(FileEditorURLMutationPolicy.remappedURL(
            sourceFile,
            moving: sourceFile,
            to: destinationFile
        ) == destinationFile)

        let sourceDirectory = URL(fileURLWithPath: "/project/src")
        let destinationDirectory = URL(fileURLWithPath: "/project/lib")
        let child = URL(fileURLWithPath: "/project/src/features/a.swift")
        let movedChild = URL(fileURLWithPath: "/project/lib/features/a.swift")
        #expect(FileEditorURLMutationPolicy.remappedURL(
            child,
            moving: sourceDirectory,
            to: destinationDirectory
        ) == movedChild)

        let requestID = UUID()
        let remappedRequests = FileEditorURLMutationPolicy.remappingValues(
            [child: requestID],
            moving: sourceDirectory,
            to: destinationDirectory
        )
        #expect(remappedRequests[child] == nil)
        #expect(remappedRequests[movedChild] == requestID)
    }

    @Test func fileEditorURLMutation_dirtyDeleteGuardIncludesDirectoryDescendants() {
        let dirtyChild = URL(fileURLWithPath: "/project/src/a.swift")
        let unaffected = URL(fileURLWithPath: "/project/tests/a.swift")
        let roots = [URL(fileURLWithPath: "/project/src")]
        let affected = Set([dirtyChild, unaffected]).filter {
            FileEditorURLMutationPolicy.isAffected($0, by: roots)
        }

        #expect(affected == [dirtyChild])
    }

    @Test func fileEditorURLMutation_detectsExactAndDirectoryDescendantCollisions() {
        let missingTargetTab = URL(fileURLWithPath: "/project/lib/a.swift")
        let sourceFile = URL(fileURLWithPath: "/project/src/a.swift")
        let exactMove = FileExplorerURLMove(source: sourceFile, destination: missingTargetTab)
        #expect(FileEditorURLMutationPolicy.collisionURL(
            openURLs: [sourceFile, missingTargetTab],
            applying: [exactMove]
        ) == missingTargetTab)

        let directoryMove = FileExplorerURLMove(
            source: URL(fileURLWithPath: "/project/src"),
            destination: URL(fileURLWithPath: "/project/lib")
        )
        #expect(FileEditorURLMutationPolicy.collisionURL(
            openURLs: [sourceFile, missingTargetTab],
            applying: [directoryMove]
        ) == missingTargetTab)
    }

    // MARK: - Preview tabs

    @Test @MainActor func openPreview_replacesExistingPreview() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")

        try await fixture.openAndWait(a, preview: true)
        try await fixture.openAndWait(b, preview: true)

        #expect(fixture.editor.openTabs.map(\.url) == [b])
        #expect(fixture.editor.openTabs.first?.isPreview == true)
        #expect(fixture.editor.front == .editor)
    }

    @Test @MainActor func pinnedTab_survivesTheNextPreview() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")

        try await fixture.openAndWait(a, preview: true)
        fixture.editor.pin(a)  // double-click on the chip
        try await fixture.openAndWait(b, preview: true)

        #expect(fixture.editor.openTabs.map(\.url) == [a, b])
        #expect(fixture.editor.openTabs.map(\.isPreview) == [false, true])

        // Tree double-click on an open preview pins it.
        fixture.editor.open(b, preview: false)
        #expect(fixture.editor.openTabs.map(\.isPreview) == [false, false])
    }

    @Test @MainActor func firstEdit_pinsPreviewAndPublishesUnsavedName() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")

        try await fixture.openAndWait(a, preview: true)
        fixture.edit(a, to: "mine\n")

        #expect(fixture.editor.openTabs.first?.isPreview == false)
        #expect(fixture.editor.dirtyTabs == [a])
        #expect(fixture.files.unsavedTabNames == ["a.swift"])
    }

    @Test @MainActor func save_pinsPreviewEvenWithoutEdits() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")

        try await fixture.openAndWait(a, preview: true)
        fixture.editor.saveActiveTab()

        #expect(fixture.editor.openTabs.first?.isPreview == false)
    }

    // MARK: - Diff tab

    @Test @MainActor func openDiff_replacesFilePreviewAndComesToFront() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")

        try await fixture.openAndWait(a, preview: false)
        try await fixture.openAndWait(b, preview: true)
        fixture.editor.focusTerminal()
        fixture.editor.openDiff(.workingTree, url: b)

        #expect(fixture.editor.openTabs.map(\.url) == [a])
        #expect(fixture.editor.diffTab?.kind == .diff(.workingTree))
        #expect(fixture.editor.diffTab?.isPreview == true)
        #expect(fixture.editor.isDiffActive)
        #expect(fixture.editor.front == .editor)
        #expect(fixture.editor.tabs.map(\.id) == [.file(a), .diff])
    }

    @Test @MainActor func openDiff_replacesPreviousDiffAndCoexistsWithTheFileTab() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")

        try await fixture.openAndWait(a, preview: false)
        fixture.editor.openDiff(.workingTree, url: a)
        fixture.editor.openDiff(.commit(hash: "abc", path: "a.swift"), url: a)

        #expect(fixture.editor.tabs.map(\.id) == [.file(a), .diff])
        #expect(fixture.editor.diffTab?.kind == .diff(.commit(hash: "abc", path: "a.swift")))

        // Pin is for file tabs; the diff stays the preview.
        fixture.editor.pin(a)
        #expect(fixture.editor.diffTab?.isPreview == true)
    }

    @Test @MainActor func filePreview_replacesDiffTab() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")

        fixture.editor.openDiff(.workingTree, url: a)
        try await fixture.openAndWait(b, preview: true)

        #expect(fixture.editor.diffTab == nil)
        #expect(!fixture.editor.isDiffActive)
        #expect(fixture.editor.openTabs.map(\.url) == [b])
    }

    /// Open file from the diff card: a pinned open leaves the diff tab open
    /// behind the file.
    @Test @MainActor func pinnedOpen_keepsDiffTab() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")

        fixture.editor.openDiff(.workingTree, url: a)
        try await fixture.openAndWait(a, preview: false)

        #expect(fixture.editor.tabs.map(\.id) == [.file(a), .diff])
        #expect(!fixture.editor.isDiffActive)

        fixture.editor.selectDiff()
        #expect(fixture.editor.isDiffActive)
        fixture.editor.select(a)
        #expect(!fixture.editor.isDiffActive)
        #expect(fixture.editor.activeTabURL == a)
    }

    @Test @MainActor func closeDiff_revealsFileTabOrTerminal() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")

        fixture.editor.openDiff(.workingTree, url: a)
        fixture.editor.closeActiveTab()  // ⌘W with the diff in front
        #expect(fixture.editor.diffTab == nil)
        #expect(fixture.editor.front == .terminal)

        try await fixture.openAndWait(a, preview: false)
        fixture.editor.openDiff(.workingTree, url: a)
        fixture.editor.closeDiff()
        #expect(fixture.editor.front == .editor)
        #expect(!fixture.editor.isDiffActive)
        #expect(fixture.editor.activeTabURL == a)
    }

    @Test @MainActor func diffTab_isNotPersisted() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")
        fixture.editor.attach()

        try await fixture.openAndWait(a, preview: false)
        fixture.editor.openDiff(.workingTree, url: b)
        fixture.editor.flushEditorSession(reason: "test")

        let saved = try #require(FileEditorSessionPersistence.load(
            forProjectKey: fixture.projectKey,
            defaults: fixture.defaults
        ))
        #expect(saved.openFilePaths == [a.standardizedFileURL.path])
    }

    /// Changes rows and History files are highlighted by the diff tab.
    @Test func diffTab_highlightMapping() {
        let url = URL(fileURLWithPath: "/repo/a.swift")
        let unstaged = GitFileChange(path: "a.swift", indexStatus: ".", workTreeStatus: "M", section: .modified)
        let staged = GitFileChange(path: "a.swift", indexStatus: "M", workTreeStatus: ".", section: .staged)
        let workingTree = EditorTab(url: url, kind: .diff(.workingTree), isPreview: true)
        let commit = EditorTab(url: url, kind: .diff(.commit(hash: "abc", path: "a.swift")), isPreview: true)
        let file = EditorTab(url: url, isPreview: false)

        #expect(workingTree.showsDiff(of: unstaged, selectedChange: unstaged))
        #expect(!workingTree.showsDiff(of: staged, selectedChange: unstaged))
        #expect(!workingTree.showsDiff(of: unstaged, selectedChange: nil))
        #expect(!commit.showsDiff(of: unstaged, selectedChange: unstaged))
        #expect(!file.showsDiff(of: unstaged, selectedChange: unstaged))

        #expect(commit.showsDiff(ofCommit: "abc", path: "a.swift"))
        #expect(!commit.showsDiff(ofCommit: "def", path: "a.swift"))
        #expect(!workingTree.showsDiff(ofCommit: "abc", path: "a.swift"))
    }

    // MARK: - Markdown preview

    @Test @MainActor func markdownPreview_isPerTabAndOnlyForAMarkdownTabInFront() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let readme = try fixture.file("README.md", "# Hi\n")
        let code = try fixture.file("a.swift", "a\n")

        try await fixture.openAndWait(readme, preview: false)
        #expect(fixture.editor.canToggleMarkdownPreview)
        #expect(!fixture.editor.showsMarkdownPreview)  // opens on Source

        fixture.editor.toggleMarkdownPreview()
        #expect(fixture.editor.showsMarkdownPreview)

        // Terminal in front: ⇧⌘V is not the editor's.
        fixture.editor.focusTerminal()
        #expect(!fixture.editor.canToggleMarkdownPreview)
        fixture.editor.toggleMarkdownPreview()
        fixture.editor.select(readme)
        #expect(fixture.editor.showsMarkdownPreview)

        // Not Markdown: no toggle, and the README keeps its mode.
        try await fixture.openAndWait(code, preview: false)
        #expect(!fixture.editor.canToggleMarkdownPreview)
        #expect(!fixture.editor.showsMarkdownPreview)
        fixture.editor.select(readme)
        #expect(fixture.editor.showsMarkdownPreview)

        // The diff tab in front of the README.
        fixture.editor.openDiff(.workingTree, url: readme)
        #expect(!fixture.editor.canToggleMarkdownPreview)

        // Reopened, a tab starts on Source again.
        fixture.editor.closeDiff()
        fixture.editor.close(readme)
        try await fixture.openAndWait(readme, preview: true)
        #expect(!fixture.editor.showsMarkdownPreview)
    }

    // MARK: - Closing a dirty tab

    @Test @MainActor func closeDirty_saveWritesThenCloses() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        fixture.editor.confirmDirtyClose = { _ in .save }

        #expect(fixture.editor.close(a))

        #expect(try String(contentsOf: a, encoding: .utf8) == "mine\n")
        #expect(fixture.editor.openTabs.isEmpty)
        #expect(fixture.editor.front == .terminal)
        #expect(fixture.files.unsavedTabNames.isEmpty)
    }

    @Test @MainActor func closeDirty_discardDropsEditsAndCloses() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        fixture.editor.confirmDirtyClose = { _ in .discard }

        #expect(fixture.editor.close(a))

        #expect(try String(contentsOf: a, encoding: .utf8) == "a\n")
        #expect(fixture.editor.openTabs.isEmpty)
        #expect(fixture.files.unsavedTabNames.isEmpty)
    }

    @Test @MainActor func closeDirty_cancelKeepsTabAndEdits() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        fixture.editor.confirmDirtyClose = { _ in .cancel }

        #expect(!fixture.editor.close(a))

        #expect(fixture.editor.openTabs.map(\.url) == [a])
        #expect(fixture.editor.dirtyTabs == [a])
        #expect(fixture.editor.tabStorages[a]?.string == "mine\n")
        #expect(try String(contentsOf: a, encoding: .utf8) == "a\n")
    }

    /// A failed write is not a close: the buffer is the only copy of the edits.
    @Test @MainActor func closeDirty_saveFailureKeepsTab() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        try FileManager.default.removeItem(at: a)
        fixture.editor.confirmDirtyClose = { _ in .save }

        #expect(!fixture.editor.close(a))

        #expect(fixture.editor.openTabs.map(\.url) == [a])
        #expect(fixture.editor.dirtyTabs == [a])
        #expect(fixture.recorder.saveFailures.map(\.url) == [a])
    }

    // MARK: - Disk conflicts

    @Test @MainActor func conflict_keepMineLetsTheNextSaveOverwrite() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")

        try "theirs\n".write(to: a, atomically: true, encoding: .utf8)
        fixture.editor.reloadOpenTabsAfterFileSystemChange()
        #expect(fixture.editor.conflicts == [a])

        // Without consent ⌘S refuses; the banner, not the error line, says so.
        fixture.editor.saveActiveTab()
        #expect(try String(contentsOf: a, encoding: .utf8) == "theirs\n")
        #expect(fixture.editor.conflicts == [a])
        #expect(fixture.files.errorMessage == nil)

        fixture.editor.resolveConflict(a, .keepMine)
        #expect(fixture.editor.conflicts.isEmpty)
        // Another watcher pass over the same disk version must not re-raise it.
        fixture.editor.reloadOpenTabsAfterFileSystemChange()
        #expect(fixture.editor.conflicts.isEmpty)

        fixture.editor.saveActiveTab()
        #expect(try String(contentsOf: a, encoding: .utf8) == "mine\n")
        #expect(fixture.editor.dirtyTabs.isEmpty)
    }

    @Test @MainActor func conflict_keepMineIsWithdrawnByAFurtherDiskChange() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")

        try "theirs\n".write(to: a, atomically: true, encoding: .utf8)
        fixture.editor.reloadOpenTabsAfterFileSystemChange()
        fixture.editor.resolveConflict(a, .keepMine)

        try "theirs again\n".write(to: a, atomically: true, encoding: .utf8)
        fixture.editor.reloadOpenTabsAfterFileSystemChange()
        #expect(fixture.editor.conflicts == [a])

        fixture.editor.saveActiveTab()
        #expect(try String(contentsOf: a, encoding: .utf8) == "theirs again\n")
        #expect(fixture.editor.dirtyTabs == [a])
    }

    @Test @MainActor func conflict_reloadDropsEditsAndReadsDisk() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        let editedStorage = try #require(fixture.editor.tabStorages[a])

        try "theirs\n".write(to: a, atomically: true, encoding: .utf8)
        fixture.editor.reloadOpenTabsAfterFileSystemChange()
        fixture.editor.resolveConflict(a, .reload)

        #expect(try await waitUntil { fixture.editor.tabStorages[a]?.string == "theirs\n" })
        #expect(fixture.editor.dirtyTabs.isEmpty)
        #expect(fixture.editor.conflicts.isEmpty)
        // A reload publishes a new storage object (undo-range crash avoidance).
        #expect(fixture.editor.tabStorages[a] !== editedStorage)
    }

    // MARK: - Session and context changes

    @Test @MainActor func sessionRestore_excludesPreviewTabs() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let a = try fixture.file("a.swift", "a\n")
        let b = try fixture.file("b.swift", "b\n")
        fixture.editor.attach()

        try await fixture.openAndWait(a, preview: false)
        try await fixture.openAndWait(b, preview: true)
        fixture.editor.flushEditorSession(reason: "test")

        let saved = try #require(FileEditorSessionPersistence.load(
            forProjectKey: fixture.projectKey,
            defaults: fixture.defaults
        ))
        #expect(saved.openFilePaths == [a.standardizedFileURL.path])

        let restored = EditorStore(
            files: FileExplorerStore(),
            projects: fixture.projects,
            sessionDefaults: fixture.defaults
        )
        restored.attach()
        #expect(try await waitUntil { restored.tabStorages[a] != nil })
        #expect(restored.openTabs.map(\.url) == [a])
        #expect(restored.openTabs.first?.isPreview == false)
    }

    @Test @MainActor func contextApprover_refusesWhenADirtyTabCannotBeSaved() async throws {
        let fixture = try EditorFixture()
        defer { fixture.tearDown() }
        let otherProject = fixture.directory.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: otherProject, withIntermediateDirectories: true)
        let firstID = try #require(fixture.projects.activeProjectID)
        fixture.projects.addOrActivateProject(otherProject)
        let otherID = try #require(fixture.projects.activeProjectID)
        #expect(otherID != firstID)
        #expect(fixture.projects.activateProject(id: firstID))

        let a = try fixture.file("a.swift", "a\n")
        try await fixture.openAndWait(a, preview: false)
        fixture.edit(a, to: "mine\n")
        try FileManager.default.removeItem(at: a)

        #expect(!fixture.projects.activateProject(id: otherID))

        #expect(fixture.projects.activeProjectID == firstID)
        #expect(fixture.recorder.saveFailures.map(\.url) == [a])
        #expect(fixture.editor.dirtyTabs == [a])
    }

    private var defaultsSuiteName: String {
        "openowl.file-editor-session.tests"
    }

    private func makeDefaults() throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: defaultsSuiteName))
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        return defaults
    }
}

// MARK: - Fixture

@MainActor
private final class SaveFailureRecorder {
    var saveFailures: [SaveFailure] = []
}

/// A temp project with its own ProjectStore / FileExplorerStore / EditorStore
/// and a private defaults suite. Alerts are answered by closures.
@MainActor
private struct EditorFixture {
    let directory: URL
    let projectURL: URL
    let defaults: UserDefaults
    let projects: ProjectStore
    let files = FileExplorerStore()
    let editor: EditorStore
    let recorder = SaveFailureRecorder()
    private let suiteName: String

    init() throws {
        let suiteName = "openowl.editor-store.tests.\(UUID().uuidString)"
        self.suiteName = suiteName
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-editor-store-\(UUID().uuidString)", isDirectory: true)
        projectURL = directory.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        projects = ProjectStore(
            storeURL: directory.appendingPathComponent("openowl.json"),
            unreadableStoreAlertPresenter: { _ in }
        )
        projects.addOrActivateProject(projectURL)
        editor = EditorStore(files: files, projects: projects, sessionDefaults: defaults)
        let recorder = recorder
        editor.reportSaveFailures = { recorder.saveFailures.append(contentsOf: $0) }
        editor.confirmDirtyClose = { _ in
            Issue.record("unexpected close prompt")
            return .cancel
        }
    }

    var projectKey: String? {
        FileEditorSessionPersistence.projectKey(for: projectURL)
    }

    func file(_ name: String, _ content: String) throws -> URL {
        let url = projectURL.appendingPathComponent(name)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Opens and waits until the read landed and the loading gate is down,
    /// so edits count as edits.
    func openAndWait(_ url: URL, preview: Bool) async throws {
        editor.open(url, preview: preview)
        #expect(try await waitUntil {
            editor.activeTabURL == url && editor.tabStorages[url] != nil && !editor.isEditorLoading
        })
    }

    /// What the editor coordinator does on a keystroke.
    func edit(_ url: URL, to text: String) {
        guard let storage = editor.tabStorages[url] else {
            Issue.record("no buffer for \(url.lastPathComponent)")
            return
        }
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        editor.activeTabTextDidChange()
    }

    func tearDown() {
        // The session cache is process-wide; leave no entry for this project.
        FileEditorSessionPersistence.save(
            FileEditorSession(openFilePaths: [], activeFilePath: nil),
            forProjectKey: projectKey,
            defaults: defaults
        )
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async throws -> Bool {
    for _ in 0..<300 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
