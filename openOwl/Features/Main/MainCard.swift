import SwiftUI

/// Bordered card of the main column (REQ-011). With the terminal in front: a
/// 36pt header naming the focused pane, the remote-takeover banner under it,
/// then the content; with a file tab in front: `EditorCard`; with the diff
/// tab in front: `DiffCard`. All three stay mounted and `EditorStore.front`
/// (plus `isDiffActive`) flips which one is visible. The border
/// turns accent while a terminal pane of the card has keyboard focus, and
/// teal while the focused pane is driven by a remote client.
struct MainCard<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(EditorStore.self) private var editorStore
    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Chrome {
        case idle
        case focused
        case remote
    }

    var body: some View {
        let activeTab = workspace.tabs.first { $0.id == workspace.activeTabID }
        let focusedPaneID = workspace.activeFocusedPaneID
        let remoteOwner = focusedPaneID.flatMap { ghosttyManager.remoteOwners[$0] }
        let showsEditor = editorStore.front == .editor
        let showsDiff = showsEditor && editorStore.isDiffActive
        let chrome = showsEditor ? Chrome.idle : chrome(activeTab: activeTab, remoteOwner: remoteOwner)
        let shape = RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius, style: .continuous)

        ZStack {
            VStack(spacing: 0) {
                header(tab: activeTab, paneID: focusedPaneID)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Over the content, not in the stack: the banner must not
                    // shrink the pane while a pinned viewer keeps the desktop size.
                    .overlay(alignment: .top) {
                        if let focusedPaneID, let remoteOwner {
                            RemoteTakeoverBanner(owner: remoteOwner) {
                                ghosttyManager.takeBackRemoteSize(paneID: focusedPaneID)
                            }
                        }
                    }
            }
            .opacity(showsEditor ? 0 : 1)
            .allowsHitTesting(!showsEditor)
            .accessibilityHidden(showsEditor)

            EditorCard()
                .opacity(showsEditor && !showsDiff ? 1 : 0)
                .allowsHitTesting(showsEditor && !showsDiff)
                .accessibilityHidden(!showsEditor || showsDiff)

            DiffCard()
                .opacity(showsDiff ? 1 : 0)
                .allowsHitTesting(showsDiff)
                .accessibilityHidden(!showsDiff)
        }
        .background(AppPalette.card)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(borderColor(chrome), lineWidth: 1)
                .allowsHitTesting(false)
                .animation(AppMotion.focus.animation(reduceMotion: reduceMotion), value: chrome)
        }
        // 3pt ring outside the border, drawn in the gutter.
        .background {
            RoundedRectangle(cornerRadius: AppSpacing.cardCornerRadius + 3, style: .continuous)
                .fill(ringColor(chrome))
                .padding(-3)
                .animation(AppMotion.focus.animation(reduceMotion: reduceMotion), value: chrome)
        }
    }

    private func chrome(activeTab: TerminalTabState?, remoteOwner: RemoteOwner?) -> Chrome {
        if remoteOwner != nil { return .remote }
        guard let activeTab, let keyPaneID = ghosttyManager.keyboardFocusPaneID,
              activeTab.splitTree.containsPane(keyPaneID) else { return .idle }
        return .focused
    }

    private func borderColor(_ chrome: Chrome) -> Color {
        switch chrome {
        case .idle: return AppPalette.border
        case .focused: return AppPalette.accent.opacity(0.5)
        case .remote: return AppPalette.remoteBorder
        }
    }

    private func ringColor(_ chrome: Chrome) -> Color {
        switch chrome {
        case .idle: return .clear
        case .focused: return AppPalette.accent.opacity(0.08)
        case .remote: return AppPalette.remote.opacity(0.1)
        }
    }

    // MARK: - Header

    private func header(tab: TerminalTabState?, paneID: UUID?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 13))
                .foregroundStyle(AppPalette.textFaint)

            if let tab {
                Text(workspace.displayTitle(for: tab))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppPalette.textPrimary)
                    .lineLimit(1)
            }

            if let paneID, let pwd = workspace.panePwds[paneID] {
                Text((pwd as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                    .help(pwd)
            }

            Spacer(minLength: 8)

            if let branch = gitStore.statusSnapshot?.branch {
                BranchChip(branch: branch)
            }

            SidebarIconButton(systemImage: "square.split.2x1", help: "Split Right (⌘D)") {
                workspace.splitCurrent(axis: .horizontal)
            }
            SidebarIconButton(systemImage: "square.split.1x2", help: "Split Down (⇧⌘D)") {
                workspace.splitCurrent(axis: .vertical)
            }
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
}

private struct BranchChip: View {
    let branch: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11))
            Text(branch)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(AppPalette.textMuted)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(shape.fill(AppPalette.hover))
        .overlay(shape.strokeBorder(AppPalette.border, lineWidth: 1))
        .help("Branch \(branch)")
    }
}
