import AppKit
import SwiftUI
import CodeEditSourceEditor
import CodeEditLanguages
import CodeEditTextView

let editorConfiguration = SourceEditorConfiguration(
    appearance: .init(
        theme: EditorTheme(
            text: .init(color: AppPalette.ns.textPrimary),
            insertionPoint: AppPalette.ns.accent,
            invisibles: .init(color: AppEditorTheme.invisibles),
            background: AppPalette.ns.card,
            lineHighlight: AppPalette.ns.hover,
            selection: AppEditorTheme.selection,
            keywords: .init(color: AppEditorTheme.keyword),
            commands: .init(color: AppEditorTheme.command),
            types: .init(color: AppEditorTheme.type),
            attributes: .init(color: AppEditorTheme.attribute),
            variables: .init(color: AppEditorTheme.variable),
            values: .init(color: AppEditorTheme.value),
            numbers: .init(color: AppEditorTheme.number),
            strings: .init(color: AppEditorTheme.string),
            characters: .init(color: AppEditorTheme.character),
            comments: .init(color: AppEditorTheme.comment)
        ),
        font: .monospacedSystemFont(ofSize: 12, weight: .regular),
        wrapLines: true
    ),
    // Keep soft-wrap, kill chrome that steals width or
    // paints over the leading glyphs (fold ribbon sits in the gutter and was
    // covering the first characters of tree lines like `│   ├──`).
    layout: .init(
        additionalTextInsets: NSEdgeInsets(top: 2, left: 0, bottom: 2, right: 10)
    ),
    peripherals: .init(
        showGutter: true,
        showMinimap: false,
        showReformattingGuide: false,
        showFoldingRibbon: false
    )
)

/// Configuration used when a file is opened in "large file" mode: same visual
/// theme as `editorConfiguration` but read-only, so the user can browse the
/// content without forcing CodeEditSourceEditor's edit pipeline to run on a
/// many-megabyte buffer.
let readOnlyEditorConfiguration = SourceEditorConfiguration(
    appearance: editorConfiguration.appearance,
    behavior: .init(isEditable: false, isSelectable: true),
    layout: editorConfiguration.layout,
    peripherals: editorConfiguration.peripherals
)

// MARK: - Bounds observer (AppKit → SwiftUI)

/// Reports NSView bounds after AppKit layout — more reliable than GeometryReader
/// alone while the card's width animates (inspector, sidebar).
private struct EditorBoundsObserver: NSViewRepresentable {
    var onChange: (CGSize) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = LayoutWatchView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? LayoutWatchView)?.onChange = onChange
    }

    private final class LayoutWatchView: NSView {
        var onChange: ((CGSize) -> Void)?
        private var last: CGSize = .zero

        override func layout() {
            super.layout()
            let size = bounds.size
            guard abs(size.width - last.width) > 0.5
                    || abs(size.height - last.height) > 0.5 else { return }
            last = size
            onChange?(size)
        }
    }
}

// MARK: - Dirty Tracking Coordinator

/// Detects text changes in SourceEditor and marks the active tab as dirty.
///
/// Also pins the **wrap width**. CodeEdit wraps at
/// `viewport.width − layoutManager.edgeInsets.horizontal`, and the first layout
/// can run before the host has its real width — baking a wrap point of a few
/// glyphs that never recovers on its own.
private class EditTracker: TextViewCoordinator {
    var onTextChanged: (() -> Void)?
    weak var controller: TextViewController?

    /// Last host width we applied — avoids redundant work during live resize.
    private var lastAppliedHostWidth: CGFloat = -1

    func prepareCoordinator(controller: TextViewController) {
        self.controller = controller
        // The bounds observer can fire before this runs, while `controller` is
        // still nil, so the first pass has to come from here.
        DispatchQueue.main.async { [weak self] in
            self?.relayout()
        }
    }

    /// Re-pin insets and re-wrap against the host's current width. Cheap to
    /// over-call: a width we already applied returns immediately.
    func relayout() {
        guard let controller, let textView = controller.textView else { return }
        controller.view.layoutSubtreeIfNeeded()
        let hostWidth = controller.view.bounds.width
        guard hostWidth >= 100 else {
            // Collapsed host or pre-layout: forget the applied width so the next
            // real one re-applies. Expanding back to the same width would
            // otherwise dedupe away, leaving wrap baked at the collapsed size.
            lastAppliedHostWidth = -1
            return
        }
        if abs(hostWidth - lastAppliedHostWidth) < 1 { return }
        lastAppliedHostWidth = hostWidth

        // Leading = gutter; trailing = small padding. Wrap width is
        // viewport − left − right, so this is the only right inset.
        let leading = max(textView.textInsets.left, 40)
        let trailingPadding: CGFloat = 14
        textView.textInsets = HorizontalEdgeInsets(left: leading, right: trailingPadding)
        textView.lineBreakStrategy = .word

        // Match text view width to the real host, then re-wrap.
        if abs(textView.frame.width - hostWidth) > 0.5 {
            textView.frame.size.width = hostWidth
        }
        _ = textView.updateFrameIfNeeded()
        textView.layoutManager.setNeedsLayout()
        _ = textView.layoutManager.layoutLines()
        textView.needsLayout = true
        textView.needsDisplay = true
    }

    func textViewDidChangeText(controller: TextViewController) {
        onTextChanged?()
    }

    func textViewDidChangeSelection(controller: TextViewController, newPositions: [CursorPosition]) {}

    func destroy() {
        // Deliberately does NOT clear `controller`. One EditTracker is shared by
        // every tab's editor, and `.id(storage)` rebuilds on tab switch — SwiftUI
        // registers the incoming controller before tearing the outgoing one down,
        // so clearing here would null out the live controller and `relayout()`
        // would silently no-op forever. `controller` is weak; the dying instance
        // drops out on its own.
        //
        // Resetting the width is still required: without it the incoming editor
        // gets deduped away at an identical host width and never has its insets
        // applied.
        lastAppliedHostWidth = -1
    }
}

// MARK: - EditorCard

/// The editor half of the main card (REQ-011), shown while
/// `EditorStore.front == .editor`. Stays mounted behind the terminal
/// otherwise, so the SourceEditor and its undo history survive the switch.
struct EditorCard: View {
    @Environment(EditorStore.self) private var editorStore
    @Environment(FileExplorerStore.self) private var files
    @Environment(ProjectStore.self) private var projectStore
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Dirty tracking coordinator (shared across tab switches)
    @State private var editTracker = EditTracker()

    var body: some View {
        VStack(spacing: 0) {
            if let tab = editorStore.activeTab {
                header(for: tab)
            }

            FileErrorBanner()

            if let url = editorStore.activeTabURL, editorStore.conflicts.contains(url) {
                DiskChangeBanner(
                    onReload: { editorStore.resolveConflict(url, .reload) },
                    onKeepMine: { editorStore.resolveConflict(url, .keepMine) },
                    onShowDiff: { showGitDiff(for: url) }
                )
            }

            ZStack {
                editorContentArea
                heavyProgressOverlay
            }
        }
        .onAppear {
            let store = editorStore
            editTracker.onTextChanged = { [weak store] in
                store?.activeTabTextDidChange()
            }
            editorStore.attach()
        }
        .onChange(of: projectStore.activeKind) { _, _ in
            editorStore.activeContextDidChange()
        }
        .onChange(of: files.fileSystemRevision) { _, _ in
            editorStore.reloadOpenTabsAfterFileSystemChange()
        }
        .onDisappear {
            editorStore.detach()
        }
        .onChange(of: isReadyForFocus) { _, ready in
            guard ready else { return }
            // Next turn: the SourceEditor for this storage registers its
            // controller with the tracker during this update.
            DispatchQueue.main.async {
                if let textView = editTracker.controller?.textView {
                    textView.window?.makeFirstResponder(textView)
                }
                editorStore.editorFocusDidLand()
            }
        }
        // The SourceEditor stays mounted under the preview; it must not keep
        // the keyboard, or typing would edit text nobody can see.
        .onChange(of: editorStore.showsMarkdownPreview) { _, showsPreview in
            guard showsPreview, let textView = editTracker.controller?.textView,
                  textView.window?.firstResponder === textView else { return }
            textView.window?.makeFirstResponder(nil)
        }
        // ⌘S only while the editor is in front; ⌘W goes through the Terminal
        // menu's Close Tab, which routes to the editor in the same case.
        .background {
            if editorStore.front == .editor {
                Button("") { editorStore.saveActiveTab() }
                    .keyboardShortcut("s", modifiers: [.command])
                    .hidden()
            }
        }
    }

    /// The file an open asked to focus is in front with its editor up.
    private var isReadyForFocus: Bool {
        guard let url = editorStore.pendingEditorFocusURL else { return false }
        return editorStore.front == .editor
            && !editorStore.isDiffActive
            && editorStore.activeTabURL == url
            && !editorStore.isEditorLoading
            && editorStore.tabStorages[url] != nil
            // Lands once the tab is back on Source.
            && !editorStore.showsMarkdownPreview
    }

    /// The banner's Show diff. Nothing diffs the unsaved buffer against the
    /// changed file on disk, so this opens the file's git diff (disk against
    /// the index or HEAD) — what changed on disk relative to the repository.
    private func showGitDiff(for url: URL) {
        gitStore.openDiff(
            forFileURL: url,
            repositoryCandidateURL: files.projectURL ?? url.deletingLastPathComponent()
        ) { fileURL in
            editorStore.openDiff(.workingTree, url: fileURL)
        }
    }

    // MARK: - Header

    private func header(for tab: EditorTab) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(breadcrumb(for: tab.url).enumerated()), id: \.offset) { _, crumb in
                Text(crumb)
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .layoutPriority(-1)
                Text("›")
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
            }

            Text(tab.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.textPrimary)
                .lineLimit(1)
                .help(tab.url.path)

            if editorStore.dirtyTabs.contains(tab.url) {
                Text("Edited")
                    .font(.system(size: 11))
                    .foregroundStyle(AppPalette.modified)
            }

            Spacer(minLength: 8)

            if editorStore.activeTabSupportsMarkdownPreview {
                MarkdownModeControl(showsPreview: tab.showsMarkdownPreview) {
                    editorStore.toggleMarkdownPreview()
                }
                KeyHint(keys: AppCommand.command(.toggleMarkdownPreview).shortcut!.display, label: nil)
                    .padding(.trailing, 4)
            }

            KeyHint(keys: "⌘S", label: "save")
        }
        .padding(.horizontal, 12)
        .frame(height: AppSpacing.cardHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }

    /// Folders from the Files root down to the file; a file outside the root
    /// shows its abbreviated parent path as one crumb.
    private func breadcrumb(for url: URL) -> [String] {
        let parent = url.deletingLastPathComponent().standardizedFileURL
        if let root = files.projectURL?.standardizedFileURL {
            if parent.path == root.path {
                return [root.lastPathComponent]
            }
            if parent.path.hasPrefix(root.path + "/") {
                let relative = parent.path.dropFirst(root.path.count + 1)
                return [root.lastPathComponent] + relative.split(separator: "/").map(String.init)
            }
        }
        return [(parent.path as NSString).abbreviatingWithTildeInPath]
    }

    // MARK: - Content

    @ViewBuilder
    private var editorContentArea: some View {
        @Bindable var editorStore = editorStore
        if let url = editorStore.activeTabURL {
            if editorStore.isActiveTabImage, let image = editorStore.previewImage {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .background(AppPalette.base)
            } else if !editorStore.isActiveTabImage, let storage = editorStore.tabStorages[url] {
                let isLargeMode = editorStore.largeModeTabs.contains(url)
                VStack(spacing: 0) {
                    if isLargeMode {
                        largeFileBanner(for: url)
                    }
                    let showsPreview = editorStore.showsMarkdownPreview
                    ZStack {
                        // Stays mounted while the terminal is in front (opacity 0)
                        // and under the Markdown preview. Unmounting there would
                        // rebuild the editor on every switch back, and rebuilding
                        // clears undo — see the .id note.
                        SourceEditor(
                            storage,
                            language: isLargeMode ? CodeLanguage.default : CodeLanguage.detectLanguageFrom(url: url),
                            configuration: isLargeMode ? readOnlyEditorConfiguration : editorConfiguration,
                            state: $editorStore.editorState,
                            coordinators: [editTracker]
                        )
                        // Identity tracks the storage object, not the file on disk.
                        // A reload swaps in a new NSTextStorage and must rebuild the
                        // editor around it; a save leaves the object alone and must
                        // not — `write(atomically:)` replaces the inode, so keying
                        // this on the disk signature rebuilt the editor on every ⌘S
                        // and `setTextStorage` cleared the undo stack each time.
                        .id(ObjectIdentifier(storage))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        // Sole re-wrap trigger: AppKit reports real bounds after it
                        // finishes layout, which covers inspector / sidebar resize
                        // and tab switch without racing SwiftUI's timing.
                        .background(
                            EditorBoundsObserver { _ in
                                editTracker.relayout()
                            }
                        )
                        .allowsHitTesting(!showsPreview)
                        .accessibilityHidden(showsPreview)

                        if showsPreview {
                            MarkdownPreview(storage: storage)
                                .transition(.opacity.animation(AppMotion.viewMode.animation(reduceMotion: reduceMotion)))
                        }
                    }
                }
            }
        } else {
            Spacer()
            EmptyStateView(
                "Select a file to edit",
                subtitle: "Click a file in the explorer or use ⌘P",
                systemImage: "doc.text",
                density: .compact
            )
            .frame(maxWidth: .infinity)
            Spacer()
        }
    }

    @ViewBuilder
    private var heavyProgressOverlay: some View {
        if let text = editorStore.heavyProgressText {
            Color.black.opacity(0.22)
                .overlay {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.large)
                        Text(text)
                            .font(AppFonts.caption)
                            .foregroundStyle(AppPalette.textSecondary)
                    }
                    .padding(20)
                    .background(AppPalette.elevated)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(AppPalette.border, lineWidth: 1)
                    )
                }
        }
    }

    /// Yellow banner shown above the editor for tabs in large-file mode.
    /// Tapping "Enable Anyway" lifts the restriction for the current tab,
    /// triggering a SourceEditor reconfiguration with the file's real
    /// language and editable config.
    @ViewBuilder
    private func largeFileBanner(for url: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(AppFonts.toolbarIcon)
            Text("Large file — syntax highlighting and editing disabled.")
                .font(AppFonts.caption)
                .foregroundStyle(AppPalette.textSecondary)
            Spacer(minLength: 8)
            Button("Enable Anyway") {
                editorStore.enableLargeFileEditing(url)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.orange.opacity(0.10))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.orange.opacity(0.25)).frame(height: 1)
        }
    }
}

// MARK: - Source / Preview

/// Segmented "Source | Preview" in a Markdown tab's header: 24pt segments,
/// radius 5, inside a radius-7 group; the selected one on `selected`.
private struct MarkdownModeControl: View {
    let showsPreview: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            segment("Source", isSelected: !showsPreview)
            segment("Preview", isSelected: showsPreview)
        }
        .padding(2)
        .overlay(
            RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                .strokeBorder(AppPalette.chipBorder, lineWidth: 1)
        )
    }

    private func segment(_ title: String, isSelected: Bool) -> some View {
        Button {
            if !isSelected { onToggle() }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textMuted)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                        .fill(isSelected ? AppPalette.selected : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Disk Change Banner

/// Under the header while the active dirty tab's file changed on disk.
/// "Show diff" opens the file's git diff as the diff tab.
private struct DiskChangeBanner: View {
    let onReload: () -> Void
    let onKeepMine: () -> Void
    let onShowDiff: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(AppPalette.warning)
            Text("This file changed on disk while you were editing.")
                .font(.system(size: 12))
                .foregroundStyle(AppPalette.warningBannerText)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Show diff", action: onShowDiff)
                .help("Open the file's git diff: the version on disk against the repository")
            Button("Reload from disk", action: onReload)
                .help("Discard your unsaved edits and load the version on disk")
            Button("Keep mine", action: onKeepMine)
                .help("Keep your edits; the next ⌘S overwrites the version on disk")
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 10))
        .background(AppPalette.warningBannerBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppPalette.warningBannerBorder)
                .frame(height: 1)
        }
    }
}
