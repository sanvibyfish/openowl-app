import SwiftUI

/// Top row of the main column (REQ-011): the current Space's terminal tabs,
/// a divider and the open files and diff (EditorStore), "+", then the Files / Changes
/// inspector toggles on the right. One active chip across both groups: the
/// one whose content is in front of the card. Empty parts
/// of the row drag the window; while the sidebar is hidden the row leaves
/// room for the traffic lights and offers "show sidebar".
struct TabStrip: View {
    let showsSidebarButton: Bool
    let onShowSidebar: () -> Void

    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(EditorStore.self) private var editorStore
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(AgentStatusStore.self) private var agents
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 6) {
            if showsSidebarButton {
                SidebarIconButton(systemImage: "sidebar.left", help: "Show Sidebar (⌃⌘S)", action: onShowSidebar)
            }

            // Chips and "+" sit together on the left; once the chips outgrow
            // the row they scroll and "+" stays fixed beside them (inside a
            // horizontal ScrollView the plus lost hit-testing on macOS).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    terminalChips
                    fileChips
                    newTabButton
                }
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            terminalChips
                            fileChips
                        }
                    }
                    newTabButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            InspectorToggleButton(tab: .files, shortcut: "⌘⇧E", badge: nil)
            InspectorToggleButton(tab: .changes, shortcut: "⌘⇧G", badge: gitStore.statusSnapshot?.changeCount)
        }
        .padding(.leading, showsSidebarButton ? WindowChrome.trafficLightsInset : 10)
        .padding(.trailing, 12)
        .frame(height: AppSpacing.tabRowHeight)
        .background {
            ZStack {
                AppPalette.windowBase
                WindowDragArea()
            }
        }
        .animation(AppMotion.tabChip.animation(reduceMotion: reduceMotion), value: workspace.visibleTabs.map(\.id))
        .animation(AppMotion.tabChip.animation(reduceMotion: reduceMotion), value: editorStore.tabs.map(\.id))
        .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: workspace.activeTabID)
        .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: editorStore.activeTabURL)
        .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: editorStore.isDiffActive)
        .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: editorStore.front)
    }

    @ViewBuilder
    private var terminalChips: some View {
        let tabs = workspace.visibleTabs
        ForEach(tabs) { tab in
            TerminalTabChip(
                title: workspace.displayTitle(for: tab),
                isActive: editorStore.front == .terminal && workspace.activeTabID == tab.id,
                isRemote: tab.splitTree.allPaneIDs.contains { ghosttyManager.remoteOwners[$0] != nil },
                agentState: agentState(of: tab),
                canClose: tabs.count > 1,
                selection: selection,
                onSelect: {
                    editorStore.focusTerminal()
                    workspace.selectTab(id: tab.id)
                },
                onClose: { workspace.closeTab(id: tab.id) }
            )
            .transition(AppMotion.transition(
                .scale(scale: 0.9, anchor: .leading).combined(with: .opacity),
                reduceMotion: reduceMotion
            ))
        }
    }

    /// Needs you wins over working; done and idle panes show nothing on a chip.
    private func agentState(of tab: TerminalTabState) -> AgentState? {
        let states = tab.splitTree.allPaneIDs.compactMap { agents.panes[$0]?.state }
        if states.contains(.needsYou) { return .needsYou }
        if states.contains(.working) { return .working }
        return nil
    }

    /// A 1×16 divider, then one chip per open file, then the diff.
    @ViewBuilder
    private var fileChips: some View {
        let tabs = editorStore.tabs
        if !tabs.isEmpty {
            Rectangle()
                .fill(AppPalette.inputBorder)
                .frame(width: 1, height: 16)
        }
        ForEach(tabs) { tab in
            let isDiff = tab.kind != .file
            FileTabChip(
                tab: tab,
                isActive: editorStore.front == .editor && (isDiff
                    ? editorStore.isDiffActive
                    : !editorStore.isDiffActive && editorStore.activeTabURL == tab.url),
                isDirty: !isDiff && editorStore.dirtyTabs.contains(tab.url),
                selection: selection,
                onSelect: { isDiff ? editorStore.selectDiff() : editorStore.select(tab.url) },
                onPin: { if !isDiff { editorStore.pin(tab.url) } },
                onClose: {
                    if isDiff {
                        editorStore.closeDiff()
                    } else {
                        editorStore.close(tab.url)
                    }
                }
            )
            .transition(AppMotion.transition(
                .scale(scale: 0.9, anchor: .leading).combined(with: .opacity),
                reduceMotion: reduceMotion
            ))
        }
    }

    private var newTabButton: some View {
        SidebarIconButton(systemImage: "plus", help: "New Tab (⌘T)") {
            editorStore.focusTerminal()
            workspace.newTab()
            workspace.notifyContextChange()
        }
    }
}

private struct TerminalTabChip: View {
    let title: String
    let isActive: Bool
    let isRemote: Bool
    let agentState: AgentState?
    let canClose: Bool
    let selection: Namespace.ID
    let onSelect: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isRemote ? "iphone" : "terminal")
                .font(.system(size: 13))
                .foregroundStyle(isRemote ? AppPalette.remote : (isActive ? AppPalette.textPrimary : AppPalette.textMuted))

            if let agentState {
                AgentStatusGlyph(state: agentState, size: 9)
            }

            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(isActive ? AppPalette.textPrimary : AppPalette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)

            if canClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppPalette.textMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Space stays reserved so the chip does not jump on hover.
                .opacity(hovering || isActive ? 1 : 0)
                .help("Close Tab")
                .accessibilityLabel("Close tab \(title)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, canClose ? 4 : 10)
        .frame(maxWidth: 220)
        .frame(height: AppSpacing.tabChipHeight)
        .background { background }
        .contentShape(RoundedRectangle(cornerRadius: AppSpacing.tabChipCornerRadius, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .help(title)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
    }

    /// The active fill slides between chips (matchedGeometryEffect); under
    /// Reduce Motion it fades instead.
    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: AppSpacing.tabChipCornerRadius, style: .continuous)
        if isActive {
            let fill = shape.fill(AppPalette.selected)
                .overlay(shape.strokeBorder(AppPalette.chipBorder, lineWidth: 1))
            if reduceMotion {
                fill.transition(.opacity)
            } else {
                fill.matchedGeometryEffect(id: TabChipSelection.id, in: selection)
            }
        } else if hovering {
            shape.fill(AppPalette.hover)
        }
    }
}

/// Shared by terminal and file chips so the active fill slides across the
/// divider between the two groups.
private enum TabChipSelection {
    static let id = "activeTab"
}

/// An open file or the diff: language tag, name (italic while preview; a diff
/// is always a preview and adds a "diff" suffix), × — a dot while the buffer
/// is unsaved, × again on hover. Double-click pins a file preview.
private struct FileTabChip: View {
    let tab: EditorTab
    let isActive: Bool
    let isDirty: Bool
    let selection: Namespace.ID
    let onSelect: () -> Void
    let onPin: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var isDiff: Bool { tab.kind != .file }

    var body: some View {
        HStack(spacing: 6) {
            if let tag = languageTag {
                Text(tag)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tagColor)
            }

            Text(tab.name)
                .font(.system(size: 13))
                .italic(tab.isPreview)
                .foregroundStyle(isActive ? AppPalette.textPrimary : AppPalette.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)

            if isDiff {
                Text("diff")
                    .font(.system(size: 11))
                    .foregroundStyle(AppPalette.textFaint)
            }

            closeButton
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(maxWidth: 220)
        .frame(height: AppSpacing.tabChipHeight)
        .background { background }
        .contentShape(RoundedRectangle(cornerRadius: AppSpacing.tabChipCornerRadius, style: .continuous))
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(TapGesture(count: 2).onEnded { onPin() })
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .help(tab.url.path)
        .contextMenu {
            if tab.isPreview && !isDiff {
                Button("Keep Open", action: onPin)
            }
            Button("Close", action: onClose)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isDiff ? "\(tab.name), diff" : (tab.isPreview ? "\(tab.name), preview" : tab.name))
        .accessibilityValue(isDirty ? "Edited" : "")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Group {
                if isDirty && !hovering {
                    Circle()
                        .fill(AppPalette.textMuted)
                        .frame(width: 7, height: 7)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppPalette.textMuted)
                }
            }
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Space stays reserved so the chip does not jump on hover.
        .opacity(isDirty || hovering || isActive ? 1 : 0)
        .help(isDirty ? "Close (unsaved changes)" : "Close Tab")
        .accessibilityLabel("Close tab \(tab.name)")
    }

    /// Lower-cased extension, e.g. "swift", "md"; none for extensionless files.
    private var languageTag: String? {
        let ext = tab.url.pathExtension.lowercased()
        return ext.isEmpty ? nil : String(ext.prefix(5))
    }

    private var tagColor: Color {
        switch tab.url.pathExtension.lowercased() {
        case "swift": return AppPalette.modified
        case "md", "markdown": return AppPalette.accent
        default: return AppPalette.textFaint
        }
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: AppSpacing.tabChipCornerRadius, style: .continuous)
        if isActive {
            let fill = shape.fill(AppPalette.selected)
                .overlay(shape.strokeBorder(AppPalette.chipBorder, lineWidth: 1))
            if reduceMotion {
                fill.transition(.opacity)
            } else {
                fill.matchedGeometryEffect(id: TabChipSelection.id, in: selection)
            }
        } else if hovering {
            shape.fill(AppPalette.hover)
        }
    }
}

/// Files / Changes button: opens the inspector on that tab, or collapses it
/// when that tab is already showing.
private struct InspectorToggleButton: View {
    let tab: InspectorTab
    let shortcut: String
    let badge: Int?

    @Environment(InspectorStore.self) private var inspector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var isActive: Bool {
        inspector.isExpanded && inspector.activeTab == tab
    }

    var body: some View {
        Button {
            inspector.toggle(tab)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 14))
                Text(tab.title)
                    .font(.system(size: 13))
                if let badge, badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppPalette.windowBase)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(AppPalette.modified))
                }
            }
            .foregroundStyle(isActive || hovering ? AppPalette.textPrimary : AppPalette.textMuted)
            .padding(.horizontal, 8)
            .frame(height: AppSpacing.tabChipHeight)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                    .fill(isActive ? AppPalette.selected : (hovering ? AppPalette.hover : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("\(tab.title) (\(shortcut))")
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
    }
}
