import AppKit
import Observation
import CodeEditSourceEditor

// MARK: - Editor Tab

/// A file or a diff open in the main card (REQ-011). At most one tab is a
/// preview: it renders italic and the next preview open replaces it; opening
/// a file again without preview, double-clicking its chip, editing it or ⌘S
/// pins it. A diff is always the preview and cannot be pinned.
struct EditorTab: Identifiable, Equatable {
    enum Kind: Equatable {
        case file
        case diff(DiffTarget)
    }

    /// A diff of a file and that file's own tab can be open together, so the
    /// URL alone does not identify a tab. There is at most one diff tab.
    enum ID: Hashable {
        case file(URL)
        case diff
    }

    var url: URL
    var kind: Kind = .file
    var isPreview: Bool
    /// A Markdown file tab shows the rendered preview instead of its source
    /// (REQ-011 T7). Session only; every newly opened tab starts on Source.
    var showsMarkdownPreview = false
    var id: ID { kind == .file ? .file(url) : .diff }
    var name: String { url.lastPathComponent }
    var isMarkdown: Bool { kind == .file && MarkdownDocument.isMarkdown(url) }

    /// Whether a Changes row is the diff this tab shows. `GitChangesStore`
    /// diffs one selection at a time; a working-tree diff tab displays it.
    func showsDiff(of change: GitFileChange, selectedChange: GitFileChange?) -> Bool {
        kind == .diff(.workingTree) && selectedChange?.id == change.id
    }

    /// Whether a file of an expanded commit in History is this tab's diff.
    func showsDiff(ofCommit hash: String, path: String) -> Bool {
        kind == .diff(.commit(hash: hash, path: path))
    }
}

/// What a diff tab shows (REQ-011 T5). The diff text is not held here:
/// `GitChangesStore` loads it for its one selection, which the opener points
/// at the same diff before calling `EditorStore.openDiff`.
enum DiffTarget: Equatable {
    /// The file's staged, unstaged or untracked change: the Changes selection.
    case workingTree
    /// One file of a commit; `path` is relative to the repository root.
    case commit(hash: String, path: String)
}

struct FileEditorSession: Codable, Equatable {
    var openFilePaths: [String]
    var activeFilePath: String?
}

/// A tab whose buffer could not be written. Carried out of the save routines so
/// the caller can decide whether to block the action that prompted the save.
struct SaveFailure {
    let url: URL
    let message: String
    /// Refused because the file changed on disk; the editor's disk-change
    /// banner offers the way out.
    var isDiskConflict = false
}

struct FileEditorDiskSignature: Equatable {
    let modifiedAt: Date?
    let fileSize: Int
    let fileIdentifier: UInt64?
}

enum FileEditorDiskSignatureProvider {
    static func signature(for url: URL) -> FileEditorDiskSignature? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        guard let fileSize = (attributes[.size] as? NSNumber)?.intValue,
              fileSize >= 0 else {
            return nil
        }
        return FileEditorDiskSignature(
            modifiedAt: attributes[.modificationDate] as? Date,
            fileSize: fileSize,
            fileIdentifier: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        )
    }
}

struct FileEditorReadRequest {
    let id: UUID
    let sessionGeneration: UUID
    let signature: FileEditorDiskSignature
}

enum FileEditorReloadCommitPolicy {
    static func shouldCommit(
        isTabOpen: Bool,
        isDirty: Bool,
        request: FileEditorReadRequest,
        currentRequestID: UUID?,
        currentSessionGeneration: UUID,
        currentDiskSignature: FileEditorDiskSignature?
    ) -> Bool {
        isTabOpen
            && !isDirty
            && request.id == currentRequestID
            && request.sessionGeneration == currentSessionGeneration
            && request.signature == currentDiskSignature
    }

    static func shouldRetry(
        isTabOpen: Bool,
        isDirty: Bool,
        request: FileEditorReadRequest,
        currentRequestID: UUID?,
        currentSessionGeneration: UUID,
        currentDiskSignature: FileEditorDiskSignature?
    ) -> Bool {
        isTabOpen
            && !isDirty
            && request.id == currentRequestID
            && request.sessionGeneration == currentSessionGeneration
            && currentDiskSignature != nil
            && request.signature != currentDiskSignature
    }
}

enum FileEditorAutomaticReadPolicy {
    static func allowsRead(
        fileSize: Int,
        isImage: Bool,
        hugeFileThreshold: Int,
        imageMaxBytes: Int
    ) -> Bool {
        isImage ? fileSize <= imageMaxBytes : fileSize < hugeFileThreshold
    }
}

enum FileEditorURLMutationPolicy {
    static func remappedURL(_ url: URL, moving source: URL, to destination: URL) -> URL? {
        let path = url.standardizedFileURL.path
        let sourcePath = source.standardizedFileURL.path
        let destinationURL = destination.standardizedFileURL
        if path == sourcePath { return destinationURL }
        guard path.hasPrefix(sourcePath + "/") else { return nil }
        let relativePath = String(path.dropFirst(sourcePath.count + 1))
        return destinationURL.appendingPathComponent(relativePath).standardizedFileURL
    }

    static func isAffected(_ url: URL, by roots: [URL]) -> Bool {
        FileExplorerStore.isURL(url, coveredByAny: roots)
    }

    static func collisionURL(
        openURLs: [URL],
        applying moves: [FileExplorerURLMove]
    ) -> URL? {
        var seen = Set<URL>()
        for openURL in openURLs {
            let mappedURL = moves.reduce(openURL.standardizedFileURL) { url, move in
                remappedURL(url, moving: move.source, to: move.destination) ?? url
            }
            guard seen.insert(mappedURL).inserted else { return mappedURL }
        }
        return nil
    }

    static func remappingValues<Value>(
        _ values: [URL: Value],
        moving source: URL,
        to destination: URL
    ) -> [URL: Value] {
        Dictionary(uniqueKeysWithValues: values.map { url, value in
            (remappedURL(url, moving: source, to: destination) ?? url, value)
        })
    }

    static func remappingSet(
        _ values: Set<URL>,
        moving source: URL,
        to destination: URL
    ) -> Set<URL> {
        Set(values.map { remappedURL($0, moving: source, to: destination) ?? $0 })
    }
}

enum FileEditorSessionPersistence {
    private static let defaultsKey = "openowl.fileExplorer.editorSessions.v1"
    private static var cache: [String: FileEditorSession]?

    static func projectKey(for projectURL: URL?) -> String? {
        projectURL?.standardizedFileURL.path
    }

    static func load(forProjectKey projectKey: String?, defaults: UserDefaults = .standard) -> FileEditorSession? {
        guard let projectKey else { return nil }
        return ensureLoaded(defaults: defaults)[projectKey]
    }

    static func save(_ session: FileEditorSession, forProjectKey projectKey: String?, defaults: UserDefaults = .standard) {
        guard let projectKey else { return }
        var all = ensureLoaded(defaults: defaults)
        let normalized = normalize(session)
        if normalized.openFilePaths.isEmpty {
            all.removeValue(forKey: projectKey)
        } else {
            all[projectKey] = normalized
        }
        cache = all
        flush(all, defaults: defaults)
    }

    static func normalize(_ session: FileEditorSession) -> FileEditorSession {
        var seen = Set<String>()
        let paths = session.openFilePaths.compactMap { path -> String? in
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { return nil }
            return normalized
        }
        let active = session.activeFilePath.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        }
        return FileEditorSession(
            openFilePaths: paths,
            activeFilePath: active.flatMap(paths.contains) == true ? active : paths.last
        )
    }

    private static func ensureLoaded(defaults: UserDefaults) -> [String: FileEditorSession] {
        if let cache { return cache }
        guard let data = defaults.data(forKey: defaultsKey) else {
            cache = [:]
            return [:]
        }
        do {
            let decoded = try JSONDecoder().decode([String: FileEditorSession].self, from: data)
            cache = decoded
            return decoded
        } catch {
            AppLogger.log("file-editor-state", "decode-failed error=%@ dataSize=%d", String(describing: error), data.count)
            defaults.set(data, forKey: defaultsKey + ".corrupt-backup")
            cache = [:]
            return [:]
        }
    }

    private static func flush(_ sessions: [String: FileEditorSession], defaults: UserDefaults) {
        if sessions.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        do {
            let data = try JSONEncoder().encode(sessions)
            defaults.set(data, forKey: defaultsKey)
        } catch {
            AppLogger.log("file-editor-state", "encode-failed error=%@ sessionCount=%d", String(describing: error), sessions.count)
        }
    }
}


// MARK: - EditorStore

/// Files open as tabs in the main card (REQ-011): tabs, buffers, dirty state,
/// disk signatures and the editor session of the current project. The tab
/// row draws these next to the terminal tabs; `front` decides which of the
/// two the card shows. Moved out of `FileExplorerView`'s `@State` so the
/// editor no longer lives inside the inspector.
@MainActor
@Observable
final class EditorStore {
    enum Front: Equatable {
        case terminal
        case editor
    }

    enum DirtyCloseDecision {
        case save
        case discard
        case cancel
    }

    enum ConflictResolution {
        case reload
        case keepMine
    }

    /// Which half of the main card is showing. Every terminal tab and the
    /// editor stay mounted either way; this only flips opacity / hit-testing.
    var front: Front = .terminal

    private(set) var openTabs: [EditorTab] = []
    private(set) var activeTabURL: URL?
    /// The diff tab, kept beside the file tabs: it has none of their
    /// URL-keyed buffers. Diffs always open as the preview, so there is at
    /// most one. Never part of the persisted session.
    private(set) var diffTab: EditorTab?
    /// The diff tab is the selected tab. `activeTabURL` keeps naming the
    /// file tab behind it, whose editor stays mounted.
    private(set) var isDiffActive = false
    /// Set by opens that hand the keyboard to the editor (⌘P, a pinned open,
    /// terminal ⌘-click). EditorCard focuses the text view once that file's
    /// editor is up, then clears it.
    private(set) var pendingEditorFocusURL: URL?
    private(set) var tabStorages: [URL: NSTextStorage] = [:]
    private(set) var previewImage: NSImage?
    /// Read by the status bar for Ln / Col.
    var editorState = SourceEditorState()
    private(set) var dirtyTabs: Set<URL> = [] {
        // Publishing names rather than URLs keeps the quit prompt readable
        // and avoids handing the store anything it could act on.
        didSet { publishUnsavedTabNames() }
    }
    /// Dirty tabs whose file changed on disk underneath the edits. The card
    /// shows the disk-change banner until the user picks Reload or Keep mine.
    private(set) var conflicts: Set<URL> = []

    /// Tabs currently in large-file mode: syntax highlighting off, read-only.
    /// User can lift this per-tab via the "Enable Anyway" banner.
    private(set) var largeModeTabs: Set<URL> = []

    /// Non-nil while a synchronous main-thread operation is expected to take
    /// long enough to look like a freeze (NSLayoutManager build/teardown for
    /// large-mode tabs). Drives a centered ProgressView overlay on the editor
    /// so the user knows the app is busy, not crashed.
    private(set) var heavyProgressText: String?
    private var heavyProgressURL: URL?

    private(set) var isEditorLoading = false

    private let editorInstanceID = UUID()
    private var tabImageCache: [URL: NSImage] = [:]
    private var tabDiskSignatures: [URL: FileEditorDiskSignature] = [:]
    private var fileReadRequestIDs: [URL: UUID] = [:]
    private var editorSessionGeneration = UUID()
    /// Overwrite consent, mapped to the disk signature the user chose Keep
    /// mine for. Kept separate from `tabDiskSignatures` so that consenting to
    /// an overwrite never implies "this tab is in sync with disk"; keyed by
    /// signature so that a *further* disk change invalidates the consent and
    /// raises the banner again — see `saveTab`.
    private var pendingOverwriteConfirmation: [URL: FileEditorDiskSignature] = [:]
    private var editorSessionProjectKey: String?
    private var persistDebounceWork: DispatchWorkItem?

    /// URLs whose huge-file confirmation dialog is currently displayed.
    /// `NSAlert.runModal()` nests an event loop that lets another open for the
    /// same URL arrive mid-modal — without this guard the user gets two
    /// stacked dialogs for one click.
    private var hugeFilePending: Set<URL> = []
    private var pendingActivationURL: URL?

    private let files: FileExplorerStore
    private let projects: ProjectStore
    private let sessionDefaults: UserDefaults

    /// Save / Don't Save / Cancel for a dirty tab being closed. Injectable so
    /// tests can answer without a modal.
    var confirmDirtyClose: @MainActor (URL) -> DirtyCloseDecision = EditorStore.runDirtyCloseAlert
    /// Reports buffers that could not be written. Injectable for tests.
    var reportSaveFailures: @MainActor ([SaveFailure]) -> Void = EditorStore.runSaveFailureAlert

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif", "webp", "heic", "heif", "ico", "svg", "icns"
    ]

    /// Cap on simultaneously open tabs. Beyond this, the oldest non-active,
    /// non-dirty tab is evicted to release its NSTextStorage / NSImage and
    /// keep memory bounded across long editing sessions.
    private static let maxOpenTabs = 10

    /// Files at or above this size open in "large file" mode: tree-sitter is
    /// bypassed (`CodeLanguage.default` returns no parser) and the editor is
    /// read-only. User can override per-tab via the "Enable Anyway" banner.
    /// Mirrors VS Code's `LARGE_FILE_SIZE_THRESHOLD` (20 MB); we pick 10 MB to
    /// stay conservative while easily covering hunspell dictionaries / configs.
    private static let largeFileThreshold: Int = 10_000_000

    /// Files at or above this size require explicit confirmation before
    /// opening. They are pinned to large-file mode (Enable Anyway is still
    /// available, but the user has been warned).
    private static let hugeFileThreshold: Int = 50_000_000

    /// NSImage decode for huge images is unbounded; cap at the same threshold.
    private static let imageMaxBytes: Int = 50_000_000

    init(files: FileExplorerStore, projects: ProjectStore, sessionDefaults: UserDefaults = .standard) {
        self.files = files
        self.projects = projects
        self.sessionDefaults = sessionDefaults
        projects.registerActiveContextChangeApprover(id: editorInstanceID) { [weak self] in
            // A store that no longer exists holds no buffers to protect.
            self?.approveActiveContextChange() ?? true
        }
    }

    /// The active file tab (the one behind the diff while the diff is selected).
    var activeTab: EditorTab? {
        openTabs.first { $0.url == activeTabURL }
    }

    /// File tabs, then the diff tab: the order the tab row draws them.
    var tabs: [EditorTab] {
        diffTab.map { openTabs + [$0] } ?? openTabs
    }

    var isActiveTabImage: Bool {
        guard let url = activeTabURL else { return false }
        return isImageURL(url)
    }

    /// The active tab is Markdown with its text loaded and editable size
    /// (large-file mode stays on Source). Decides the card header's
    /// Source / Preview control.
    var activeTabSupportsMarkdownPreview: Bool {
        guard let tab = activeTab, tab.isMarkdown else { return false }
        return tabStorages[tab.url] != nil && !largeModeTabs.contains(tab.url)
    }

    /// The active tab is showing its rendered Markdown.
    var showsMarkdownPreview: Bool {
        activeTabSupportsMarkdownPreview && activeTab?.showsMarkdownPreview == true
    }

    /// ⌘⇧V: a Markdown file tab is in front of the card.
    var canToggleMarkdownPreview: Bool {
        front == .editor && !isDiffActive && activeTabSupportsMarkdownPreview
    }

    // MARK: - Lifecycle (driven by EditorCard, which is always mounted)

    func attach() {
        files.setProject(projects.activeProjectURL)
        publishUnsavedTabNames()
        restoreEditorSession(for: projects.activeProjectURL, reason: "appear")
    }

    func activeContextDidChange() {
        flushEditorSession(reason: "context-switch-out")
        files.setProject(projects.activeProjectURL)
        clearEditorTabs(reason: "context-switch", persist: false)
        restoreEditorSession(for: projects.activeProjectURL, reason: "context-switch-in")
    }

    func detach() {
        let saveFailures = saveAllDirtyTabs()
        flushEditorSession(reason: "disappear")
        if !saveFailures.isEmpty {
            reportSaveFailures(saveFailures)
        }
    }

    /// Context-change approver registered with `ProjectStore`: every dirty
    /// tab must be written before the project / worktree / free terminal
    /// changes, or the change does not happen.
    func approveActiveContextChange() -> Bool {
        let failures = saveAllDirtyTabs()
        guard failures.isEmpty else {
            reportSaveFailures(failures)
            return false
        }
        return true
    }

    private func publishUnsavedTabNames() {
        files.publishUnsavedTabNames(
            dirtyTabs.map(\.lastPathComponent).sorted(),
            for: editorInstanceID
        )
    }

    // MARK: - Front

    /// Terminal chip, "+", ⌘T, ⌘1–9: the terminal comes back to the card.
    /// Callers then select / create the terminal tab as before.
    func focusTerminal() {
        front = .terminal
    }

    /// File chip click.
    func select(_ url: URL) {
        guard openTabs.contains(where: { $0.url == url }) else { return }
        front = .editor
        isDiffActive = false
        switchToTab(url)
    }

    /// Diff chip click.
    func selectDiff() {
        guard diffTab != nil else { return }
        front = .editor
        isDiffActive = true
    }

    // MARK: - Diff

    /// Changes list, a file of an expanded commit, Files' Open Changes and the
    /// disk-change banner: opens `target` for the file at `url` as the preview
    /// tab — replacing a file preview or the previous diff — and brings it to
    /// the card.
    func openDiff(_ target: DiffTarget, url: URL) {
        if let previewURL = openTabs.first(where: \.isPreview)?.url {
            removeTab(previewURL, reason: "preview-replaced-by-diff", selectsNeighbor: false)
        }
        diffTab = EditorTab(url: url.standardizedFileURL, kind: .diff(target), isPreview: true)
        isDiffActive = true
        front = .editor
        AppLogger.log("file-editor-state", "open-diff path=%@", url.path)
    }

    /// Diff chip ×, ⌘W while the diff is in front, and a commit click in
    /// History (the Changes selection then belongs to the commit). The file
    /// tab behind it comes forward; with no file tabs, the terminal does.
    func closeDiff() {
        guard diffTab != nil else { return }
        let wasActive = isDiffActive
        diffTab = nil
        isDiffActive = false
        if openTabs.isEmpty {
            front = .terminal
        } else if wasActive, activeTabURL == nil, pendingActivationURL == nil,
                  let lastURL = openTabs.last?.url {
            switchToTab(lastURL)
        }
    }

    // MARK: - Edits

    /// Called by the editor's coordinator on every text change. The first
    /// edit marks the tab dirty and pins a preview tab.
    func activeTabTextDidChange() {
        guard let url = activeTabURL, !isEditorLoading else { return }
        if !dirtyTabs.contains(url) {
            dirtyTabs.insert(url)
        }
        pin(url)
    }

    func pin(_ url: URL) {
        guard let index = openTabs.firstIndex(where: { $0.url == url && $0.isPreview }) else { return }
        openTabs[index].isPreview = false
        persistEditorSession(reason: "pin-tab")
    }

    func enableLargeFileEditing(_ url: URL) {
        largeModeTabs.remove(url)
    }

    /// ⌘⇧V and the card header's Source / Preview control.
    func toggleMarkdownPreview() {
        guard canToggleMarkdownPreview,
              let index = openTabs.firstIndex(where: { $0.url == activeTabURL }) else { return }
        openTabs[index].showsMarkdownPreview.toggle()
    }

    // MARK: - File System Events

    func reloadOpenTabsAfterFileSystemChange() {
        for tab in openTabs {
            guard let signature = FileEditorDiskSignatureProvider.signature(for: tab.url) else {
                if !FileManager.default.fileExists(atPath: tab.url.path) {
                    handleMissingBackingFile(tab.url)
                }
                continue
            }
            if dirtyTabs.contains(tab.url) {
                noteDiskConflictIfNeeded(tab.url, signature: signature)
            } else {
                reloadOpenTabFromDiskIfNeeded(tab.url, reason: "file-watcher")
            }
        }
    }

    /// A dirty tab whose file is no longer the version it was read from —
    /// unless the user already chose Keep mine for exactly this version.
    private func noteDiskConflictIfNeeded(_ url: URL, signature: FileEditorDiskSignature) {
        guard dirtyTabs.contains(url),
              tabDiskSignatures[url] != signature,
              pendingOverwriteConfirmation[url] != signature else { return }
        if conflicts.insert(url).inserted {
            AppLogger.log("file-editor-state", "conflict path=%@", url.path)
        }
    }

    /// Disk-change banner. Reload drops the unsaved edits and reads the file
    /// again; Keep mine lets the next ⌘S overwrite the version on disk now —
    /// a later disk change withdraws that consent and raises the banner again.
    func resolveConflict(_ url: URL, _ resolution: ConflictResolution) {
        conflicts.remove(url)
        switch resolution {
        case .keepMine:
            pendingOverwriteConfirmation[url] = FileEditorDiskSignatureProvider.signature(for: url)
            AppLogger.log("file-editor-state", "conflict-keep-mine path=%@", url.path)
        case .reload:
            pendingOverwriteConfirmation.removeValue(forKey: url)
            guard let signature = FileEditorDiskSignatureProvider.signature(for: url) else {
                files.errorMessage = "\(url.lastPathComponent) is no longer on disk, so there is nothing to reload."
                return
            }
            dirtyTabs.remove(url)
            AppLogger.log("file-editor-state", "conflict-reload path=%@", url.path)
            reloadOpenTabFromDisk(url, signature: signature, reason: "conflict-reload")
        }
    }

    func deleteNodes(_ urls: [URL]) {
        let dirtyAffectedURLs = dirtyTabs.filter {
            FileEditorURLMutationPolicy.isAffected($0, by: urls)
        }
        guard dirtyAffectedURLs.isEmpty else {
            let names = dirtyAffectedURLs.map(\.lastPathComponent).sorted().joined(separator: ", ")
            files.errorMessage = "Cannot delete files with unsaved changes: \(names)"
            return
        }

        files.deleteNodes(urls) { [weak self] deletedURLs in
            guard let self else { return }
            for tabURL in self.openTabs.map(\.url) where
                FileEditorURLMutationPolicy.isAffected(tabURL, by: deletedURLs) {
                self.handleMissingBackingFile(tabURL)
            }
        }
    }

    private func handleMissingBackingFile(_ url: URL) {
        guard openTabs.contains(where: { $0.url == url }) else { return }
        if !dirtyTabs.contains(url) {
            removeTab(url, reason: "backing-file-deleted")
            return
        }

        fileReadRequestIDs.removeValue(forKey: url)
        clearHeavyProgress(for: url)
        if pendingActivationURL == url { pendingActivationURL = nil }
        if activeTabURL == url { isEditorLoading = false }
        files.errorMessage = "\(url.lastPathComponent) was deleted on disk. Its unsaved buffer is still open."
    }

    func migrateEditorState(for move: FileExplorerURLMove) {
        let source = move.source.standardizedFileURL
        let destination = move.destination.standardizedFileURL
        let pendingReadURL = pendingActivationURL.flatMap {
            FileEditorURLMutationPolicy.remappedURL($0, moving: source, to: destination)
        }
        let interruptedReads = fileReadRequestIDs.keys.compactMap {
            FileEditorURLMutationPolicy.remappedURL($0, moving: source, to: destination)
        }

        openTabs = openTabs.map { tab in
            var tab = tab
            tab.url = FileEditorURLMutationPolicy.remappedURL(
                tab.url,
                moving: source,
                to: destination
            ) ?? tab.url
            return tab
        }
        activeTabURL = activeTabURL.map {
            FileEditorURLMutationPolicy.remappedURL($0, moving: source, to: destination) ?? $0
        }
        pendingActivationURL = pendingActivationURL.map {
            FileEditorURLMutationPolicy.remappedURL($0, moving: source, to: destination) ?? $0
        }
        heavyProgressURL = heavyProgressURL.map {
            FileEditorURLMutationPolicy.remappedURL($0, moving: source, to: destination) ?? $0
        }
        tabStorages = FileEditorURLMutationPolicy.remappingValues(
            tabStorages, moving: source, to: destination
        )
        tabImageCache = FileEditorURLMutationPolicy.remappingValues(
            tabImageCache, moving: source, to: destination
        )
        tabDiskSignatures = FileEditorURLMutationPolicy.remappingValues(
            tabDiskSignatures, moving: source, to: destination
        )
        pendingOverwriteConfirmation = FileEditorURLMutationPolicy.remappingValues(
            pendingOverwriteConfirmation, moving: source, to: destination
        )
        fileReadRequestIDs = FileEditorURLMutationPolicy.remappingValues(
            fileReadRequestIDs, moving: source, to: destination
        )
        dirtyTabs = FileEditorURLMutationPolicy.remappingSet(
            dirtyTabs, moving: source, to: destination
        )
        conflicts = FileEditorURLMutationPolicy.remappingSet(
            conflicts, moving: source, to: destination
        )
        largeModeTabs = FileEditorURLMutationPolicy.remappingSet(
            largeModeTabs, moving: source, to: destination
        )
        hugeFilePending = FileEditorURLMutationPolicy.remappingSet(
            hugeFilePending, moving: source, to: destination
        )

        // Reads already running captured the old URL. Replace their IDs and
        // restart only tabs that do not yet have a usable buffer, so an old
        // completion cannot strand a renamed tab in its loading state.
        for url in interruptedReads {
            fileReadRequestIDs.removeValue(forKey: url)
            guard !dirtyTabs.contains(url),
                  tabStorages[url] == nil,
                  tabImageCache[url] == nil else { continue }
            if url == pendingReadURL {
                isEditorLoading = true
                startOpeningFileContent(url, needsLargeMode: largeModeTabs.contains(url))
            } else if let signature = FileEditorDiskSignatureProvider.signature(for: url) {
                reloadOpenTabFromDisk(url, signature: signature, reason: "file-moved-during-read")
            }
        }

        persistEditorSession(reason: "file-moved")
    }

    func approveMoves(_ moves: [FileExplorerURLMove]) -> Bool {
        guard let collisionURL = FileEditorURLMutationPolicy.collisionURL(
            openURLs: openTabs.map(\.url),
            applying: moves
        ) else { return true }
        files.errorMessage = "Cannot move files because \(collisionURL.lastPathComponent) is already open."
        return false
    }

    // MARK: - Open

    /// Files tree single click, ⌘P and terminal ⌘-click open a preview;
    /// a tree double click opens pinned. An already-open file is activated
    /// (and pinned when `preview` is false). Brings the editor to the card.
    ///
    /// - Parameter focusEditor: move the keyboard into the editor once the
    ///   file is up — for ⌘P, pinned opens and terminal ⌘-click, not for a
    ///   tree single click, which keeps focus in the tree.
    func open(_ url: URL, preview: Bool, focusEditor: Bool = false) {
        // Already-modal de-dupe: a runModal() below is currently waiting on
        // user input for this URL, ignore re-entrant calls (see hugeFilePending).
        if hugeFilePending.contains(url) { return }
        pendingEditorFocusURL = focusEditor ? url : nil

        // Already open — switch and refresh from disk if the backing file changed.
        // Dirty tabs keep the in-memory buffer to avoid clobbering user edits.
        if openTabs.contains(where: { $0.url == url }) {
            if !preview { pin(url) }
            front = .editor
            isDiffActive = false
            if activeTabURL != url {
                switchToTab(url)
            } else {
                reloadOpenTabFromDiskIfNeeded(url, reason: "reopen-active")
            }
            return
        }

        guard let fileSize = fileSize(for: url) else {
            AppLogger.log("file-editor-state", "open-skip reason=size-unknown path=%@", url.path)
            files.errorMessage = "Could not read the size of \(url.lastPathComponent) — it may have been moved or its permissions changed."
            return
        }

        let isImage = isImageURL(url)
        let needsLargeMode = !isImage && fileSize >= Self.largeFileThreshold

        // Huge files (>= 50 MB) require explicit confirmation. Skip the prompt
        // for images — NSImage handles its own decoding cost and we cap them
        // by `imageMaxBytes` below.
        if !isImage && !FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: fileSize,
            isImage: false,
            hugeFileThreshold: Self.hugeFileThreshold,
            imageMaxBytes: Self.imageMaxBytes
        ) {
            hugeFilePending.insert(url)
            defer { hugeFilePending.remove(url) }

            let alert = NSAlert()
            alert.messageText = "Open large file?"
            alert.informativeText = """
            \(url.lastPathComponent) is \(Self.formattedSize(fileSize)).
            It will open in plain-text, read-only mode without syntax highlighting.
            """
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            alert.alertStyle = .warning
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        if isImage && !FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: fileSize,
            isImage: true,
            hugeFileThreshold: Self.hugeFileThreshold,
            imageMaxBytes: Self.imageMaxBytes
        ) {
            AppLogger.log("file-editor-state", "open-skip reason=image-too-large path=%@ size=%d",
                          url.path, fileSize)
            return
        }

        // A preview takes the place of the existing preview tab (never dirty:
        // the first edit pins it). It is taken down without activating a
        // neighbour — the new tab becomes active once its read lands. The
        // diff tab, when open, is that preview.
        if preview {
            diffTab = nil
        }
        isDiffActive = false
        let tab = EditorTab(url: url, isPreview: preview)
        if preview, let previewIndex = openTabs.firstIndex(where: \.isPreview) {
            removeTab(openTabs[previewIndex].url, reason: "preview-replaced", persist: false, selectsNeighbor: false)
            openTabs.insert(tab, at: min(previewIndex, openTabs.count))
        } else {
            evictOldestTabIfNeeded()
            openTabs.append(tab)
        }
        pendingActivationURL = url
        isEditorLoading = true
        if needsLargeMode {
            largeModeTabs.insert(url)
        }
        front = .editor
        persistEditorSession(reason: "open-tab", activeOverride: url)
        AppLogger.log("file-editor-state", "open-tab path=%@ preview=%d tabs=%d",
                      url.path, preview ? 1 : 0, openTabs.count)

        startOpeningFileContent(url, needsLargeMode: needsLargeMode)
    }

    private func startOpeningFileContent(
        _ url: URL,
        needsLargeMode: Bool,
        signature: FileEditorDiskSignature? = nil
    ) {
        guard let request = beginFileRead(for: url, signature: signature) else {
            // The tab is already in `openTabs` and persisted; without taking it
            // back down the user gets a tab that shows nothing and never will.
            failFileRead(
                url,
                closingTab: true,
                persistRemoval: true,
                reason: "open-stat-failed",
                message: "Could not read \(url.lastPathComponent) — it may have been moved or its permissions changed."
            )
            return
        }
        pendingActivationURL = url

        if isImageURL(url) {
            Task.detached(priority: .userInitiated) {
                let image = NSImage(contentsOf: url)
                await MainActor.run {
                    let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                    guard FileEditorReloadCommitPolicy.shouldCommit(
                        isTabOpen: self.openTabs.contains(where: { $0.url == url })
                            && self.pendingActivationURL == url,
                        isDirty: self.dirtyTabs.contains(url),
                        request: request,
                        currentRequestID: self.fileReadRequestIDs[url],
                        currentSessionGeneration: self.editorSessionGeneration,
                        currentDiskSignature: currentSignature
                    ) else {
                        self.handleRejectedFileRead(
                            url,
                            request: request,
                            currentDiskSignature: currentSignature,
                            isEligible: self.pendingActivationURL == url,
                            retry: { latestSignature in
                                self.startOpeningFileContent(
                                    url,
                                    needsLargeMode: needsLargeMode,
                                    signature: latestSignature
                                )
                            },
                            onReject: {
                                if self.pendingActivationURL == url { self.pendingActivationURL = nil }
                                self.isEditorLoading = false
                            }
                        )
                        return
                    }
                    guard let image else {
                        self.failFileRead(
                            url,
                            closingTab: true,
                            persistRemoval: true,
                            reason: "open-image-decode-failed",
                            message: "Could not open \(url.lastPathComponent) — the image could not be decoded."
                        )
                        return
                    }
                    self.tabImageCache[url] = image
                    self.tabDiskSignatures[url] = request.signature
                    self.fileReadRequestIDs.removeValue(forKey: url)
                    self.previewImage = image
                    self.activeTabURL = url
                    if self.pendingActivationURL == url { self.pendingActivationURL = nil }
                    self.isEditorLoading = false
                }
            }
        } else {
            Task.detached(priority: .userInitiated) {
                let content: String
                do {
                    content = try String(contentsOf: url, encoding: .utf8)
                } catch {
                    // Never substitute an empty buffer here. The tab would
                    // commit, the signature check would still pass (the file on
                    // disk never changed), and the first ⌘S would truncate the
                    // real file to whatever the user typed into what looks like
                    // an empty document. Permission denied, a file deleted
                    // between stat and read, and non-UTF-8 content all land here.
                    await MainActor.run {
                        guard self.isCurrentFileRead(request, for: url) else { return }
                        self.failFileRead(
                            url,
                            closingTab: true,
                            persistRemoval: true,
                            reason: "open-read-failed",
                            message: "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
                        )
                    }
                    return
                }
                let storage = NSTextStorage(string: content)

                // Show the progress overlay BEFORE committing the new tab —
                // assigning `activeTabURL` synchronously triggers SourceEditor
                // / NSLayoutManager to build line layout for the entire
                // buffer, blocking the main thread for several seconds on
                // large files. The 50ms sleep yields one SwiftUI render cycle
                // so the spinner actually paints before the freeze.
                if needsLargeMode {
                    await MainActor.run {
                        guard self.isCurrentFileRead(request, for: url) else { return }
                        self.setHeavyProgress("Loading \(url.lastPathComponent)…", for: url)
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }

                await MainActor.run {
                    let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                    guard FileEditorReloadCommitPolicy.shouldCommit(
                        isTabOpen: self.openTabs.contains(where: { $0.url == url })
                            && self.pendingActivationURL == url,
                        isDirty: self.dirtyTabs.contains(url),
                        request: request,
                        currentRequestID: self.fileReadRequestIDs[url],
                        currentSessionGeneration: self.editorSessionGeneration,
                        currentDiskSignature: currentSignature
                    ) else {
                        self.handleRejectedFileRead(
                            url,
                            request: request,
                            currentDiskSignature: currentSignature,
                            isEligible: self.pendingActivationURL == url,
                            retry: { latestSignature in
                                self.startOpeningFileContent(
                                    url,
                                    needsLargeMode: needsLargeMode,
                                    signature: latestSignature
                                )
                            },
                            onReject: {
                                self.clearHeavyProgress(for: url)
                                if self.pendingActivationURL == url { self.pendingActivationURL = nil }
                                self.isEditorLoading = false
                            }
                        )
                        return
                    }
                    self.tabStorages[url] = storage
                    self.tabDiskSignatures[url] = request.signature
                    self.fileReadRequestIDs.removeValue(forKey: url)
                    self.previewImage = nil
                    self.editorState = SourceEditorState()
                    self.activeTabURL = url
                    if self.pendingActivationURL == url { self.pendingActivationURL = nil }
                    if needsLargeMode {
                        self.clearHeavyProgress(for: url)
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
                await MainActor.run {
                    guard self.editorSessionGeneration == request.sessionGeneration,
                          self.activeTabURL == url,
                          self.pendingActivationURL == nil else { return }
                    self.isEditorLoading = false
                }
            }
        }
    }

    // MARK: - Session

    private func restoreEditorSession(for projectURL: URL?, reason: String) {
        let projectKey = FileEditorSessionPersistence.projectKey(for: projectURL)
        if editorSessionProjectKey == projectKey, !openTabs.isEmpty {
            AppLogger.log("file-editor-state", "restore-skip reason=already-loaded project=%@",
                          projectKey ?? "nil")
            return
        }

        editorSessionProjectKey = projectKey
        clearEditorTabs(reason: "restore-reset", persist: false)

        guard let projectKey else {
            AppLogger.log("file-editor-state", "restore-skip reason=no-project")
            return
        }
        guard let session = FileEditorSessionPersistence.load(forProjectKey: projectKey, defaults: sessionDefaults) else {
            AppLogger.log("file-editor-state", "restore-empty project=%@", projectKey)
            return
        }

        let urls = restorableURLs(from: session, projectKey: projectKey)
        guard !urls.isEmpty else {
            FileEditorSessionPersistence.save(
                FileEditorSession(openFilePaths: [], activeFilePath: nil),
                forProjectKey: projectKey,
                defaults: sessionDefaults
            )
            AppLogger.log("file-editor-state", "restore-empty-after-filter project=%@", projectKey)
            return
        }

        // Preview tabs are never persisted, so everything restored is pinned.
        openTabs = urls.map { EditorTab(url: $0, isPreview: false) }
        largeModeTabs = Set(urls.filter { shouldOpenInLargeMode($0) })
        let activePath = session.activeFilePath
        let activeURL = urls.first { $0.standardizedFileURL.path == activePath } ?? urls.last
        activeTabURL = activeURL
        isEditorLoading = activeURL != nil
        previewImage = nil
        editorState = SourceEditorState()

        AppLogger.log("file-editor-state",
                      "restore project=%@ reason=%@ saved=%d restored=%d active=%@",
                      projectKey, reason, session.openFilePaths.count, urls.count, activeURL?.path ?? "nil")
        flushEditorSession(reason: "restore-sanitized")

        for url in urls {
            loadRestoredTabContent(url)
        }
    }

    private func restorableURLs(from session: FileEditorSession, projectKey: String) -> [URL] {
        let normalized = FileEditorSessionPersistence.normalize(session)
        var urls: [URL] = []
        for path in normalized.openFilePaths {
            guard urls.count < Self.maxOpenTabs else { break }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                AppLogger.log("file-editor-state", "restore-skip reason=missing project=%@ path=%@",
                              projectKey, url.path)
                continue
            }
            guard !isDirectory.boolValue else {
                AppLogger.log("file-editor-state", "restore-skip reason=directory project=%@ path=%@",
                              projectKey, url.path)
                continue
            }
            guard let fileSize = fileSize(for: url) else {
                AppLogger.log("file-editor-state", "restore-skip reason=size-unknown project=%@ path=%@",
                              projectKey, url.path)
                continue
            }
            let isImage = isImageURL(url)
            guard FileEditorAutomaticReadPolicy.allowsRead(
                fileSize: fileSize,
                isImage: isImage,
                hugeFileThreshold: Self.hugeFileThreshold,
                imageMaxBytes: Self.imageMaxBytes
            ) else {
                AppLogger.log(
                    "file-editor-state",
                    "restore-skip reason=automatic-read-limit project=%@ path=%@ size=%d",
                    projectKey,
                    url.path,
                    fileSize
                )
                continue
            }
            urls.append(url)
        }
        return urls
    }

    private func loadRestoredTabContent(
        _ url: URL,
        signature: FileEditorDiskSignature? = nil
    ) {
        guard let request = beginFileRead(for: url, signature: signature) else {
            failFileRead(
                url,
                closingTab: true,
                persistRemoval: false,
                reason: "restore-stat-failed",
                message: "Could not restore \(url.lastPathComponent) — it may have been moved or its permissions changed."
            )
            return
        }
        guard FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: request.signature.fileSize,
            isImage: isImageURL(url),
            hugeFileThreshold: Self.hugeFileThreshold,
            imageMaxBytes: Self.imageMaxBytes
        ) else {
            failFileRead(
                url,
                closingTab: true,
                persistRemoval: false,
                reason: "restore-skip-automatic-read-limit",
                message: "Could not restore \(url.lastPathComponent) because it is too large to load automatically."
            )
            return
        }

        if isImageURL(url) {
            Task.detached(priority: .userInitiated) {
                let image = NSImage(contentsOf: url)
                await MainActor.run {
                    let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                    guard FileEditorReloadCommitPolicy.shouldCommit(
                        isTabOpen: self.openTabs.contains(where: { $0.url == url }),
                        isDirty: self.dirtyTabs.contains(url),
                        request: request,
                        currentRequestID: self.fileReadRequestIDs[url],
                        currentSessionGeneration: self.editorSessionGeneration,
                        currentDiskSignature: currentSignature
                    ) else {
                        self.handleRejectedFileRead(
                            url,
                            request: request,
                            currentDiskSignature: currentSignature,
                            retry: { latestSignature in
                                self.loadRestoredTabContent(url, signature: latestSignature)
                            },
                            onReject: {
                                if self.activeTabURL == url {
                                    self.isEditorLoading = false
                                }
                            }
                        )
                        return
                    }
                    if let image {
                        self.tabImageCache[url] = image
                        self.tabDiskSignatures[url] = request.signature
                        self.fileReadRequestIDs.removeValue(forKey: url)
                        if self.activeTabURL == url {
                            self.previewImage = image
                            self.isEditorLoading = false
                        }
                    } else {
                        self.failFileRead(
                            url,
                            closingTab: true,
                            persistRemoval: false,
                            reason: "restore-image-failed",
                            message: "Could not restore \(url.lastPathComponent) — the image could not be decoded."
                        )
                    }
                }
            }
            return
        }

        let isLargeMode = largeModeTabs.contains(url)
        Task.detached(priority: .userInitiated) {
            let content: String
            do {
                content = try String(contentsOf: url, encoding: .utf8)
            } catch {
                await MainActor.run {
                    guard self.isCurrentFileRead(request, for: url) else { return }
                    self.failFileRead(
                        url,
                        closingTab: true,
                        persistRemoval: false,
                        reason: "restore-read-failed",
                        message: "Could not restore \(url.lastPathComponent): \(error.localizedDescription)"
                    )
                }
                return
            }
            let storage = NSTextStorage(string: content)

            if isLargeMode {
                await MainActor.run {
                    guard self.isCurrentFileRead(request, for: url),
                          self.activeTabURL == url else { return }
                    self.setHeavyProgress("Restoring \(url.lastPathComponent)...", for: url)
                }
                try? await Task.sleep(for: .milliseconds(50))
            }

            await MainActor.run {
                let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                guard FileEditorReloadCommitPolicy.shouldCommit(
                    isTabOpen: self.openTabs.contains(where: { $0.url == url }),
                    isDirty: self.dirtyTabs.contains(url),
                    request: request,
                    currentRequestID: self.fileReadRequestIDs[url],
                    currentSessionGeneration: self.editorSessionGeneration,
                    currentDiskSignature: currentSignature
                ) else {
                    self.handleRejectedFileRead(
                        url,
                        request: request,
                        currentDiskSignature: currentSignature,
                        retry: { latestSignature in
                            self.loadRestoredTabContent(url, signature: latestSignature)
                        },
                        onReject: {
                            self.clearHeavyProgress(for: url)
                            if self.activeTabURL == url {
                                self.isEditorLoading = false
                            }
                        }
                    )
                    return
                }
                self.tabStorages[url] = storage
                self.tabDiskSignatures[url] = request.signature
                self.fileReadRequestIDs.removeValue(forKey: url)
                if self.activeTabURL == url {
                    self.previewImage = nil
                    self.editorState = SourceEditorState()
                    if isLargeMode {
                        self.clearHeavyProgress(for: url)
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
            await MainActor.run {
                guard self.editorSessionGeneration == request.sessionGeneration,
                      self.activeTabURL == url else { return }
                self.isEditorLoading = false
            }
        }
    }

    private func clearEditorTabs(reason: String, persist: Bool) {
        openTabs = []
        activeTabURL = nil
        tabStorages.removeAll()
        tabImageCache.removeAll()
        tabDiskSignatures.removeAll()
        pendingOverwriteConfirmation.removeAll()
        fileReadRequestIDs.removeAll()
        editorSessionGeneration = UUID()
        dirtyTabs.removeAll()
        conflicts.removeAll()
        largeModeTabs.removeAll()
        previewImage = nil
        pendingActivationURL = nil
        isEditorLoading = false
        diffTab = nil
        isDiffActive = false
        pendingEditorFocusURL = nil
        front = .terminal
        setHeavyProgress(nil, for: nil)
        if persist {
            persistEditorSession(reason: reason)
        }
        AppLogger.log("file-editor-state", "clear reason=%@ project=%@", reason, editorSessionProjectKey ?? "nil")
    }

    private func persistEditorSession(reason: String, activeOverride: URL? = nil, immediate: Bool = false) {
        guard let editorSessionProjectKey else { return }
        persistDebounceWork?.cancel()
        let activePath = (activeOverride ?? activeTabURL)?.standardizedFileURL.path
        // Preview tabs are not part of the session; an active preview leaves
        // `normalize` to pick the last pinned tab.
        let tabs = openTabs.filter { !$0.isPreview }.map { $0.url.standardizedFileURL.path }
        let projectKey = editorSessionProjectKey
        let defaults = sessionDefaults

        let work = DispatchWorkItem { [tabs, activePath, projectKey, defaults] in
            let session = FileEditorSession(openFilePaths: tabs, activeFilePath: activePath)
            FileEditorSessionPersistence.save(session, forProjectKey: projectKey, defaults: defaults)
            AppLogger.log("file-editor-state", "persist reason=%@ project=%@ tabs=%d active=%@",
                          reason, projectKey, tabs.count, activePath ?? "nil")
        }
        persistDebounceWork = work

        if immediate {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }
    }

    func flushEditorSession(reason: String) {
        persistEditorSession(reason: reason, immediate: true)
    }

    // MARK: - Reads

    private func setHeavyProgress(_ text: String?, for url: URL?) {
        heavyProgressText = text
        heavyProgressURL = text == nil ? nil : url
    }

    private func clearHeavyProgress(for url: URL) {
        guard heavyProgressURL == nil || heavyProgressURL == url else { return }
        setHeavyProgress(nil, for: nil)
    }

    private func beginFileRead(
        for url: URL,
        signature: FileEditorDiskSignature? = nil
    ) -> FileEditorReadRequest? {
        guard let signature = signature ?? FileEditorDiskSignatureProvider.signature(for: url) else {
            return nil
        }
        let request = FileEditorReadRequest(
            id: UUID(),
            sessionGeneration: editorSessionGeneration,
            signature: signature
        )
        fileReadRequestIDs[url] = request.id
        return request
    }

    private func isCurrentFileRead(_ request: FileEditorReadRequest, for url: URL) -> Bool {
        fileReadRequestIDs[url] == request.id
            && editorSessionGeneration == request.sessionGeneration
    }

    /// Single exit for a read that could not produce content.
    ///
    /// Open and restore commit the tab before the read starts, so a failure has
    /// to take it back down (`closingTab`); a reload already has usable content
    /// on screen and only needs to stop pretending it refreshed. Neither may
    /// advance `tabDiskSignatures` — marking the tab as in sync with disk makes
    /// `reloadOpenTabFromDiskIfNeeded` skip it forever, so a file that briefly
    /// failed to decode would stay stale until the app restarts.
    ///
    /// Every read path routes through here. They used to clean up separately and
    /// had drifted into three different contracts: one reported the error, one
    /// closed the tab silently, one left the spinner spinning.
    private func failFileRead(
        _ url: URL,
        closingTab: Bool,
        persistRemoval: Bool,
        reason: String,
        message: String
    ) {
        AppLogger.log("file-editor-state", "%@ path=%@", reason, url.path)
        if closingTab {
            removeTab(url, reason: reason, persist: persistRemoval)
        } else {
            fileReadRequestIDs.removeValue(forKey: url)
            clearHeavyProgress(for: url)
            if pendingActivationURL == url { pendingActivationURL = nil }
            if activeTabURL == url { isEditorLoading = false }
        }
        files.errorMessage = message
    }

    @discardableResult
    private func reloadOpenTabFromDiskIfNeeded(_ url: URL, reason: String) -> Bool {
        guard openTabs.contains(where: { $0.url == url }) else { return false }
        guard let signature = FileEditorDiskSignatureProvider.signature(for: url) else { return false }
        guard !dirtyTabs.contains(url) else {
            AppLogger.log("file-editor-state", "reload-skip reason=dirty trigger=%@ path=%@", reason, url.path)
            noteDiskConflictIfNeeded(url, signature: signature)
            return false
        }
        guard tabDiskSignatures[url] != signature else { return false }

        reloadOpenTabFromDisk(url, signature: signature, reason: reason)
        return true
    }

    /// Carries the caret across a reload, clamped to the new buffer — a file
    /// that shrank on disk leaves the old selection pointing past the end.
    private func clampedCursorPositions(
        _ positions: [CursorPosition]?,
        toLength length: Int
    ) -> [CursorPosition]? {
        guard let positions else { return nil }
        let clamped = positions.compactMap { position -> CursorPosition? in
            guard position.range.location != NSNotFound else { return nil }
            let location = min(position.range.location, length)
            return CursorPosition(
                range: NSRange(
                    location: location,
                    length: min(position.range.length, length - location)
                )
            )
        }
        return clamped.isEmpty ? nil : clamped
    }

    private func reloadOpenTabFromDisk(_ url: URL, signature: FileEditorDiskSignature, reason: String) {
        guard FileEditorAutomaticReadPolicy.allowsRead(
            fileSize: signature.fileSize,
            isImage: isImageURL(url),
            hugeFileThreshold: Self.hugeFileThreshold,
            imageMaxBytes: Self.imageMaxBytes
        ) else {
            failFileRead(
                url,
                closingTab: false,
                persistRemoval: false,
                reason: "reload-skip-automatic-read-limit",
                message: "Could not reload \(url.lastPathComponent) because it is too large to load automatically."
            )
            return
        }
        guard let request = beginFileRead(for: url, signature: signature) else { return }

        if isImageURL(url) {
            Task.detached(priority: .userInitiated) {
                let image = NSImage(contentsOf: url)
                await MainActor.run {
                    let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                    guard FileEditorReloadCommitPolicy.shouldCommit(
                        isTabOpen: self.openTabs.contains(where: { $0.url == url }),
                        isDirty: self.dirtyTabs.contains(url),
                        request: request,
                        currentRequestID: self.fileReadRequestIDs[url],
                        currentSessionGeneration: self.editorSessionGeneration,
                        currentDiskSignature: currentSignature
                    ) else {
                        self.handleRejectedFileRead(
                            url,
                            request: request,
                            currentDiskSignature: currentSignature,
                            retry: { latestSignature in
                                self.reloadOpenTabFromDisk(
                                    url,
                                    signature: latestSignature,
                                    reason: "\(reason)-disk-changed-during-read"
                                )
                            }
                        )
                        return
                    }
                    guard let image else {
                        // Keep the tab and its cached image: the previously
                        // decoded copy is still the best thing to show, and not
                        // advancing the signature leaves the retry armed.
                        self.failFileRead(
                            url,
                            closingTab: false,
                            persistRemoval: false,
                            reason: "reload-image-decode-failed",
                            message: "Could not reload \(url.lastPathComponent) — the image could not be decoded."
                        )
                        return
                    }
                    self.tabImageCache[url] = image
                    self.tabDiskSignatures[url] = request.signature
                    self.fileReadRequestIDs.removeValue(forKey: url)
                    if self.activeTabURL == url {
                        self.previewImage = image
                        self.isEditorLoading = false
                    }
                    AppLogger.log("file-editor-state", "reload-image trigger=%@ path=%@", reason, url.path)
                }
            }
            return
        }

        let shouldUseLargeMode = signature.fileSize >= Self.largeFileThreshold
        Task.detached(priority: .userInitiated) {
            let content: String
            do {
                content = try String(contentsOf: url, encoding: .utf8)
            } catch {
                await MainActor.run {
                    guard self.isCurrentFileRead(request, for: url) else { return }
                    self.failFileRead(
                        url,
                        closingTab: false,
                        persistRemoval: false,
                        reason: "reload-read-failed",
                        message: "Failed to reload \(url.lastPathComponent): \(error.localizedDescription)"
                    )
                }
                return
            }

            await MainActor.run {
                let isTabOpen = self.openTabs.contains(where: { $0.url == url })
                let isDirty = self.dirtyTabs.contains(url)
                let currentSignature = FileEditorDiskSignatureProvider.signature(for: url)
                guard FileEditorReloadCommitPolicy.shouldCommit(
                    isTabOpen: isTabOpen,
                    isDirty: isDirty,
                    request: request,
                    currentRequestID: self.fileReadRequestIDs[url],
                    currentSessionGeneration: self.editorSessionGeneration,
                    currentDiskSignature: currentSignature
                ) else {
                    if isDirty {
                        AppLogger.log(
                            "file-editor-state",
                            "reload-skip reason=dirty-during-read trigger=%@ path=%@",
                            reason,
                            url.path
                        )
                    }
                    self.handleRejectedFileRead(
                        url,
                        request: request,
                        currentDiskSignature: currentSignature,
                        retry: { latestSignature in
                            self.reloadOpenTabFromDisk(
                                url,
                                signature: latestSignature,
                                reason: "\(reason)-disk-changed-during-read"
                            )
                        }
                    )
                    return
                }
                // Publish a fresh storage rather than mutating the one the editor
                // owns. `NSTextStorage.replaceCharacters` bypasses
                // `TextView.replaceCharacters`, so CEUndoManager keeps its
                // mutations pointing at the pre-reload content and a later undo
                // replays an out-of-bounds range — an NSRangeException Swift
                // cannot catch. Swapping the object also moves the view's
                // `ObjectIdentifier` id, so SwiftUI rebuilds around this storage.
                self.tabStorages[url] = NSTextStorage(string: content)
                if self.activeTabURL == url {
                    self.editorState.cursorPositions = self.clampedCursorPositions(
                        self.editorState.cursorPositions,
                        toLength: (content as NSString).length
                    )
                }
                self.tabDiskSignatures[url] = request.signature
                self.fileReadRequestIDs.removeValue(forKey: url)
                if shouldUseLargeMode {
                    self.largeModeTabs.insert(url)
                } else {
                    self.largeModeTabs.remove(url)
                }
                if self.activeTabURL == url {
                    self.previewImage = nil
                }
                AppLogger.log("file-editor-state", "reload-text trigger=%@ path=%@", reason, url.path)
            }
        }
    }

    private func handleRejectedFileRead(
        _ url: URL,
        request: FileEditorReadRequest,
        currentDiskSignature: FileEditorDiskSignature?,
        isEligible: Bool = true,
        retry: (FileEditorDiskSignature) -> Void,
        onReject: () -> Void = {}
    ) {
        guard isCurrentFileRead(request, for: url) else { return }
        let shouldRetry = FileEditorReloadCommitPolicy.shouldRetry(
            isTabOpen: isEligible && openTabs.contains(where: { $0.url == url }),
            isDirty: dirtyTabs.contains(url),
            request: request,
            currentRequestID: fileReadRequestIDs[url],
            currentSessionGeneration: editorSessionGeneration,
            currentDiskSignature: currentDiskSignature
        )
        fileReadRequestIDs.removeValue(forKey: url)

        if shouldRetry, let currentDiskSignature {
            retry(currentDiskSignature)
        } else {
            onReject()
        }
    }

    /// `nil` when the size cannot be read. Callers must treat that as "too
    /// large to open casually", not as zero: every guard here is a *lower*
    /// bound, so a 0 fallback silently waived the large-file mode, the 50 MB
    /// confirmation and the image cap all at once.
    private func fileSize(for url: URL) -> Int? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
    }

    private func isImageURL(_ url: URL) -> Bool {
        Self.imageExtensions.contains(url.pathExtension.lowercased())
    }

    private func shouldOpenInLargeMode(_ url: URL) -> Bool {
        guard !isImageURL(url) else { return false }
        // Unknown size: assume large. Read-only plain text is a recoverable
        // wrong guess; full syntax highlighting on a huge file is not.
        guard let size = fileSize(for: url) else { return true }
        return size >= Self.largeFileThreshold
    }

    private static func formattedSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - Switch / Close

    private func switchToTab(_ url: URL, persistSession: Bool = true) {
        guard url != activeTabURL else { return }
        guard openTabs.contains(where: { $0.url == url }) else { return }

        isEditorLoading = true
        activeTabURL = url
        editorState = SourceEditorState()
        if persistSession {
            persistEditorSession(reason: "switch-tab")
        }

        let isImage = isImageURL(url)

        if isImage {
            previewImage = tabImageCache[url]
            isEditorLoading = false
            reloadOpenTabFromDiskIfNeeded(url, reason: "switch-tab")
        } else {
            previewImage = nil
            // Storage already in tabStorages — the editor keyed on it stays put
            // unless the reload below actually replaces the object.
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                guard self.activeTabURL == url else { return }
                self.isEditorLoading = false
                self.reloadOpenTabFromDiskIfNeeded(url, reason: "switch-tab")
            }
        }

        // Sync tree selection
        files.selectNode(url.standardizedFileURL.path)
    }

    /// Chip ×, ⌘W while the editor is in front. A dirty tab asks Save /
    /// Don't Save / Cancel first; returns whether the tab was closed.
    @discardableResult
    func close(_ url: URL) -> Bool {
        guard openTabs.contains(where: { $0.url == url }) else { return false }
        // A dirty tab's buffer is the only copy of the user's edits, so it is
        // only dropped on an explicit Don't Save. Save closes once the write
        // lands; a failed write keeps the tab.
        if dirtyTabs.contains(url) {
            switch confirmDirtyClose(url) {
            case .cancel:
                return false
            case .discard:
                AppLogger.log("file-editor-state", "close-discard path=%@", url.path)
            case .save:
                guard let storage = tabStorages[url] else {
                    AppLogger.log("file-editor-state", "close-blocked reason=storage-missing path=%@", url.path)
                    reportSaveFailures([SaveFailure(url: url, message: "The edits are no longer held in memory.")])
                    return false
                }
                // A person just chose Save for this one file, so a Keep mine
                // given earlier may be spent here, as with ⌘S.
                if let failure = saveTab(url, storage: storage, allowOverwriteAfterWarning: true) {
                    AppLogger.log("file-editor-state", "close-blocked path=%@ error=%@", url.path, failure.message)
                    reportSaveFailures([failure])
                    return false
                }
            }
        }

        // Closing a large-mode tab triggers synchronous NSLayoutManager
        // teardown to release the line layout cache, which can block the main
        // thread for several seconds on multi-MB plain text. Show the spinner
        // overlay first, then yield one runloop turn so SwiftUI paints it
        // before the synchronous removeValue freeze.
        let needsSpinner = largeModeTabs.contains(url) && tabStorages[url] != nil
        if needsSpinner {
            setHeavyProgress("Closing \(url.lastPathComponent)…", for: url)
            DispatchQueue.main.async {
                self.removeTab(url, reason: "close-tab")
                self.clearHeavyProgress(for: url)
            }
        } else {
            removeTab(url, reason: "close-tab")
        }
        return true
    }

    func closeActiveTab() {
        if isDiffActive {
            closeDiff()
            return
        }
        guard let url = activeTabURL else { return }
        close(url)
    }

    /// EditorCard moved the keyboard into the editor `open` asked for.
    func editorFocusDidLand() {
        pendingEditorFocusURL = nil
    }

    /// Tears a tab down and moves the selection to a neighbour.
    ///
    /// Shared by manual close and by the read-failure path. The two used to be
    /// written out separately, and the failure copy forgot to move
    /// `activeTabURL` off the tab it had just removed — a failed restore left
    /// the selection pointing at a tab that no longer existed with the loading
    /// spinner running forever.
    ///
    /// `selectsNeighbor: false` is for a preview being replaced: the incoming
    /// tab activates itself once read, so nothing else is switched to. If that
    /// read then fails, its own removal finds no active tab and picks the
    /// neighbour instead.
    private func removeTab(_ url: URL, reason: String, persist: Bool = true, selectsNeighbor: Bool = true) {
        guard let index = openTabs.firstIndex(where: { $0.url == url }) else { return }
        let wasActive = url == activeTabURL
        let ownedPendingActivation = pendingActivationURL == url

        openTabs.remove(at: index)
        tabStorages.removeValue(forKey: url)
        tabImageCache.removeValue(forKey: url)
        tabDiskSignatures.removeValue(forKey: url)
        fileReadRequestIDs.removeValue(forKey: url)
        dirtyTabs.remove(url)
        conflicts.remove(url)
        pendingOverwriteConfirmation.removeValue(forKey: url)
        largeModeTabs.remove(url)
        clearHeavyProgress(for: url)
        if pendingActivationURL == url { pendingActivationURL = nil }
        if ownedPendingActivation { isEditorLoading = false }

        if wasActive {
            activeTabURL = nil
        }
        if activeTabURL == nil, wasActive || ownedPendingActivation {
            if openTabs.isEmpty {
                previewImage = nil
                isEditorLoading = false
            } else if selectsNeighbor {
                let newIndex = min(index, openTabs.count - 1)
                let newURL = openTabs[newIndex].url
                switchToTab(newURL, persistSession: false)
            } else {
                previewImage = nil
            }
        }
        if openTabs.isEmpty {
            // The diff tab, if any, is all that is left on the editor side.
            if diffTab == nil {
                front = .terminal
            } else {
                isDiffActive = true
            }
        }
        if persist {
            persistEditorSession(reason: reason)
        }
    }

    /// LRU eviction: when the open-tab cap is reached, drop the oldest tab
    /// that is neither active nor dirty so its NSTextStorage / NSImage can
    /// be released. Skips dirty tabs to avoid silently losing edits.
    private func evictOldestTabIfNeeded() {
        guard openTabs.count >= Self.maxOpenTabs else { return }
        guard let evictURL = openTabs.first(where: {
            $0.url != activeTabURL && !dirtyTabs.contains($0.url)
        })?.url else { return }
        openTabs.removeAll { $0.url == evictURL }
        tabStorages.removeValue(forKey: evictURL)
        tabImageCache.removeValue(forKey: evictURL)
        tabDiskSignatures.removeValue(forKey: evictURL)
        pendingOverwriteConfirmation.removeValue(forKey: evictURL)
        fileReadRequestIDs.removeValue(forKey: evictURL)
        largeModeTabs.remove(evictURL)
        persistEditorSession(reason: "evict-tab")
    }

    // MARK: - Save

    /// ⌘S while the editor is in front. Pins a preview tab even when there
    /// is nothing to write.
    func saveActiveTab() {
        guard !isDiffActive, let url = activeTabURL else { return }
        pin(url)
        guard dirtyTabs.contains(url),
              let storage = tabStorages[url] else { return }
        if let failure = saveTab(url, storage: storage, allowOverwriteAfterWarning: true) {
            // A disk conflict is shown by the card's banner, with its choices.
            if !failure.isDiskConflict {
                files.errorMessage = "Failed to save \(url.lastPathComponent): \(failure.message)"
            }
        } else {
            files.errorMessage = nil
            files.refreshNow()
        }
    }

    /// Saves every dirty tab and returns the ones that could not be written.
    ///
    /// A failed tab keeps its dirty flag: clearing it unconditionally made the
    /// UI claim the edits were saved, and the `clearEditorTabs` that follows a
    /// project switch then dropped them for good.
    @discardableResult
    func saveAllDirtyTabs() -> [SaveFailure] {
        var failures: [SaveFailure] = []
        for url in Array(dirtyTabs) {
            guard let storage = tabStorages[url] else {
                // A dirty tab with no storage means eviction raced the edit —
                // internal inconsistency, not "nothing to save".
                AppLogger.log("file-editor-state", "save-failed reason=storage-missing path=%@", url.path)
                failures.append(SaveFailure(url: url, message: "The edits are no longer held in memory."))
                continue
            }
            if let failure = saveTab(url, storage: storage, allowOverwriteAfterWarning: false) {
                failures.append(failure)
            }
        }
        return failures
    }

    /// The one write path behind ⌘S, closing a dirty tab and the save-all
    /// that precedes a context change.
    ///
    /// - Parameter allowOverwriteAfterWarning: whether this call may spend an
    ///   overwrite consent the user gave with Keep mine. Only saves a person
    ///   asked for file by file pass `true`; batch saves (⌘Q, project switch)
    ///   must never overwrite a changed file on the user's behalf, because
    ///   nobody is there to read the warning.
    private func saveTab(
        _ url: URL,
        storage: NSTextStorage,
        allowOverwriteAfterWarning: Bool
    ) -> SaveFailure? {
        guard let openedSignature = tabDiskSignatures[url],
              let currentSignature = FileEditorDiskSignatureProvider.signature(for: url) else {
            let message = "The file is no longer available on disk. Your edits were not written."
            AppLogger.log("file-editor-state", "save-blocked reason=disk-unavailable path=%@", url.path)
            return SaveFailure(url: url, message: message)
        }
        if openedSignature != currentSignature {
            // Never advance `tabDiskSignatures` on a refused save. Doing so
            // marks the tab as in sync while its edits are still unwritten, so
            // `reloadOpenTabFromDiskIfNeeded` skips it forever and the editor
            // shows stale content while claiming to be current. Consent to
            // overwrite comes only from Keep mine on the disk-change banner.
            guard allowOverwriteAfterWarning,
                  pendingOverwriteConfirmation[url] == currentSignature else {
                conflicts.insert(url)
                let message = "The file changed on disk after it was opened. Your edits were not written. Choose Reload from disk or Keep mine in the editor."
                AppLogger.log("file-editor-state", "save-blocked reason=disk-changed path=%@", url.path)
                return SaveFailure(url: url, message: message, isDiskConflict: true)
            }
        }

        do {
            try storage.string.write(to: url, atomically: true, encoding: .utf8)
            tabDiskSignatures[url] = FileEditorDiskSignatureProvider.signature(for: url)
            dirtyTabs.remove(url)
            conflicts.remove(url)
            pendingOverwriteConfirmation.removeValue(forKey: url)
            return nil
        } catch {
            AppLogger.log(
                "file-editor-state",
                "save-failed path=%@ error=%@",
                url.path,
                error.localizedDescription
            )
            return SaveFailure(url: url, message: error.localizedDescription)
        }
    }

    // MARK: - Alerts

    private static func runDirtyCloseAlert(_ url: URL) -> DirtyCloseDecision {
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes you made to \(url.lastPathComponent)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    private static func runSaveFailureAlert(_ failures: [SaveFailure]) {
        let detail = failures
            .map { "• \($0.url.lastPathComponent) — \($0.message)" }
            .joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "Some edits could not be saved"
        alert.informativeText = """
        \(detail)

        These tabs stay open with your changes so nothing is lost. Fix the problem and press ⌘S again.
        """
        alert.alertStyle = .critical
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
