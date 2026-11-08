import SwiftUI

/// Top row of the main column (REQ-011): the current Space's terminal tabs,
/// "+", then the Files / Changes inspector toggles on the right. Empty parts
/// of the row drag the window; while the sidebar is hidden the row leaves
/// room for the traffic lights and offers "show sidebar".
struct TabStrip: View {
    let showsSidebarButton: Bool
    let onShowSidebar: () -> Void

    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(InspectorStore.self) private var inspector
    @Environment(GitChangesStore.self) private var gitStore
    @Environment(GhosttyAppManager.self) private var ghosttyManager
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
                    newTabButton
                }
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { terminalChips }
                    }
                    newTabButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Until T4 / T5 move the editor and diff into the card they only
            // fit in the inspector; this widens it over the card.
            if inspector.isExpanded && inspector.showsDetailForActiveTab {
                SidebarIconButton(
                    systemImage: inspector.isFullscreen
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right",
                    help: inspector.isFullscreen ? "Exit Fullscreen Panel" : "Fullscreen Panel"
                ) {
                    inspector.toggleFullscreen()
                }
            }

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
        .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: workspace.activeTabID)
    }

    // REQ-011 T4: a 1×16 divider and the file / diff chips (EditorStore.tabs)
    // follow the terminal chips.
    @ViewBuilder
    private var terminalChips: some View {
        let tabs = workspace.visibleTabs
        ForEach(tabs) { tab in
            TerminalTabChip(
                title: workspace.displayTitle(for: tab),
                isActive: workspace.activeTabID == tab.id,
                isRemote: tab.splitTree.allPaneIDs.contains { ghosttyManager.remoteOwners[$0] != nil },
                canClose: tabs.count > 1,
                selection: selection,
                onSelect: {
                    inspector.isFullscreen = false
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

    private var newTabButton: some View {
        SidebarIconButton(systemImage: "plus", help: "New Tab (⌘T)") {
            inspector.isFullscreen = false
            workspace.newTab()
            workspace.notifyContextChange()
        }
    }
}

private struct TerminalTabChip: View {
    let title: String
    let isActive: Bool
    let isRemote: Bool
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
                fill.matchedGeometryEffect(id: "activeTerminalTab", in: selection)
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
