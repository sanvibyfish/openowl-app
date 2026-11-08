import AppKit
import SwiftUI

/// One row of the Spaces list: Home (the free-terminal namespace), a root
/// project, or one of its worktrees.
struct SpaceRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case home
        case project
        case worktree
    }

    let kind: Kind
    let namespace: TerminalNamespace
    let title: String
    /// Branch shown on the right of a root project row.
    let meta: String?
    /// nil for Home.
    let project: ProjectItem?

    var id: TerminalNamespace { namespace }

    /// Home first, then each root project followed by its worktrees
    /// (`ProjectStore.orderedProjectTabs` order).
    static func rows(homeID: UUID, orderedProjects: [ProjectItem]) -> [SpaceRow] {
        let home = SpaceRow(kind: .home, namespace: .freeTerminal(homeID), title: "Home", meta: nil, project: nil)
        return [home] + orderedProjects.map { project in
            project.isWorktree
                ? SpaceRow(
                    kind: .worktree,
                    namespace: .project(project.id),
                    title: project.worktreeBranch ?? project.name,
                    meta: nil,
                    project: project
                )
                : SpaceRow(
                    kind: .project,
                    namespace: .project(project.id),
                    title: project.displayName,
                    meta: project.lastBranch,
                    project: project
                )
        }
    }

    /// Spaces holding at least one pane a remote client is attached to.
    static func remoteNamespaces(
        remotePaneIDs: some Sequence<UUID>,
        locate: (UUID) -> TerminalNamespace?
    ) -> Set<TerminalNamespace> {
        Set(remotePaneIDs.compactMap(locate))
    }
}

/// Left sidebar (REQ-011): header with the traffic lights, the Spaces list
/// (Home, projects, indented worktrees) and Settings / Remote access at the
/// bottom. Resizable from its right edge.
struct SpaceSidebar: View {
    static let visibleKey = "openowl.ui.sidebarVisible"
    static let widthKey = "openowl.ui.sidebarWidth"

    static func clampedWidth(_ width: Double) -> CGFloat {
        let range = AppSpacing.sidebarWidthRange
        return min(max(CGFloat(width), range.lowerBound), range.upperBound)
    }

    @Binding var width: Double
    let onQuickOpen: () -> Void
    let onHide: () -> Void

    @Environment(ProjectStore.self) private var projectStore
    @Environment(TerminalWorkspaceStore.self) private var workspace
    @Environment(GhosttyAppManager.self) private var ghosttyManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsSection.storageKey) private var settingsSection: SettingsSection = .appearance
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 0) {
            header
            spacesLabel
            spacesList
            footer
        }
        .frame(width: Self.clampedWidth(width))
        .frame(maxHeight: .infinity)
        .background(AppPalette.windowBase)
        .overlay(alignment: .trailing) {
            SidebarResizeHandle(width: $width)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: 16)
                .foregroundStyle(AppPalette.textPrimary)
                .allowsHitTesting(false)
            Text("openOwl")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppPalette.textPrimary)
                .lineLimit(1)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
            SidebarIconButton(systemImage: "magnifyingglass", help: "Quick Open (⌘P)", action: onQuickOpen)
            SidebarIconButton(systemImage: "sidebar.left", help: "Hide Sidebar (⌃⌘S)", action: onHide)
        }
        .padding(.leading, WindowChrome.trafficLightsInset)
        .padding(.trailing, 10)
        .frame(height: WindowChrome.topRowHeight)
        .background(WindowDragArea())
    }

    private var spacesLabel: some View {
        HStack(spacing: 0) {
            Text("Spaces")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.textMuted)
            Spacer(minLength: 0)
            SidebarIconButton(systemImage: "plus", help: "Add Project…") {
                projectStore.openProjectPicker()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    // MARK: - Spaces

    private var spacesList: some View {
        let rows = SpaceRow.rows(
            homeID: projectStore.freeTerminalID,
            orderedProjects: projectStore.orderedProjectTabs
        )
        let remote = SpaceRow.remoteNamespaces(
            remotePaneIDs: ghosttyManager.remoteOwners.keys,
            locate: { workspace.location(of: $0)?.namespace }
        )
        return ScrollView(.vertical) {
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    SpaceRowView(
                        row: row,
                        isSelected: projectStore.activeKind == row.namespace,
                        isRemote: remote.contains(row.namespace),
                        isBusy: row.kind == .project && projectStore.isCreatingWorktree(rootID: row.project?.id ?? ""),
                        selection: selection,
                        action: { projectStore.activate(row.namespace) }
                    )
                    .contextMenu { contextMenu(for: row) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: projectStore.activeKind)
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func contextMenu(for row: SpaceRow) -> some View {
        if let project = row.project {
            if row.kind == .project {
                Button("Create Worktree") {
                    Task { await createWorktreeReportingFailure(for: project, in: projectStore) }
                }
                .disabled(project.branchPrefix == nil || projectStore.isCreatingWorktree(rootID: project.id))
            } else {
                Button("Rename Branch…") { promptRenameWorktree(project, in: projectStore) }
            }
            Divider()
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(project.path, forType: .string)
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([project.url])
            }
            Divider()
            if row.kind == .project {
                Button("Remove Project", role: .destructive) {
                    projectStore.removeProject(id: project.id)
                }
            } else {
                let isArchiving = projectStore.isArchivingWorktree(id: project.id)
                Button(isArchiving ? "Archiving..." : "Archive Worktree", role: .destructive) {
                    Task { await WorktreeArchive.archive(wt: project, projectStore: projectStore) }
                }
                .disabled(isArchiving)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        let attached = ghosttyManager.remoteOwners.count
        return VStack(spacing: 2) {
            SidebarFooterRow(systemImage: "gearshape", title: "Settings") {
                openSettings()
            } trailing: {
                EmptyView()
            }
            SidebarFooterRow(systemImage: "iphone", title: "Remote access") {
                settingsSection = .remoteAccess
                openSettings()
            } trailing: {
                Text(attached == 0 ? "Ready" : "\(attached) attached")
                    .font(.system(size: 12))
                    .foregroundStyle(attached == 0 ? AppPalette.textFaint : AppPalette.remote)
            }
        }
        .padding(8)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
        }
    }
}

// MARK: - Rows

private struct SpaceRowView: View {
    let row: SpaceRow
    let isSelected: Bool
    let isRemote: Bool
    let isBusy: Bool
    let selection: Namespace.ID
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                glyph
                Text(row.title)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textRowIdle)
                    .lineLimit(1)
                    .layoutPriority(1)
                if isRemote {
                    Image(systemName: "iphone")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppPalette.remote)
                        .help("A remote openowl client is attached to a pane here")
                }
                Spacer(minLength: 4)
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else if let meta = row.meta {
                    Text(meta)
                        .font(.system(size: 12))
                        .foregroundStyle(AppPalette.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.leading, row.kind == .worktree ? 34 : 8)
            .padding(.trailing, 10)
            .frame(height: 32)
            .background { rowBackground }
            .contentShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(row.project?.path ?? "Free terminal")
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
    }

    @ViewBuilder
    private var glyph: some View {
        switch row.kind {
        case .home:
            SpaceMonogram(letter: "~", tint: AppPalette.textMuted)
        case .project:
            SpaceMonogram(letter: SpaceMonogram.letter(for: row.title), tint: SpaceMonogram.tint(for: row.title))
        case .worktree:
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textFaint)
                .frame(width: 14, height: 14)
        }
    }

    /// The selected fill slides between rows (matchedGeometryEffect); under
    /// Reduce Motion it fades instead.
    @ViewBuilder
    private var rowBackground: some View {
        let shape = RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
        if isSelected {
            if reduceMotion {
                shape.fill(AppPalette.selected)
                    .transition(.opacity)
            } else {
                shape.fill(AppPalette.selected)
                    .matchedGeometryEffect(id: "selection", in: selection)
            }
        } else if hovering {
            shape.fill(AppPalette.hover)
        }
    }
}

private struct SpaceMonogram: View {
    let letter: String
    let tint: Color

    static func letter(for name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(first).uppercased()
    }

    static func tint(for name: String) -> Color {
        let palette: [Color] = [.blue, .purple, .teal, .orange, .pink, .indigo, .mint, .cyan, .green]
        var hash = 0
        for scalar in name.unicodeScalars {
            hash = hash &* 31 &+ Int(scalar.value)
        }
        return palette[Int(hash.magnitude % UInt(palette.count))]
    }

    var body: some View {
        Text(letter)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 18, height: 18)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadiusSmall, style: .continuous)
                    .fill(tint.opacity(0.2))
            )
    }
}

private struct SidebarFooterRow<Trailing: View>: View {
    let systemImage: String
    let title: String
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.textMuted)
                    .frame(width: 18, height: 18)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.textRowIdle)
                    .lineLimit(1)
                Spacer(minLength: 4)
                trailing()
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                    .fill(hovering ? AppPalette.hover : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
    }
}

/// 26×26 icon button used in the sidebar header / "Spaces" label and in the
/// main column's top bar (show sidebar) while the sidebar is hidden.
struct SidebarIconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(hovering ? AppPalette.textPrimary : AppPalette.textMuted)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                        .fill(hovering ? AppPalette.hover : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
        .animation(AppMotion.hover.animation(reduceMotion: reduceMotion), value: hovering)
    }
}

/// Right-edge drag handle. Reports an absolute width from the width at drag
/// start plus the translation in global coordinates, so the handle moving
/// with the edge does not feed back into the gesture.
private struct SidebarResizeHandle: View {
    @Binding var width: Double

    @State private var dragStartWidth: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 4)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(hovering || dragStartWidth != nil ? AppPalette.accent.opacity(0.4) : AppPalette.divider)
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartWidth ?? SpaceSidebar.clampedWidth(width)
                        dragStartWidth = start
                        width = Double(SpaceSidebar.clampedWidth(Double(start + value.translation.width)))
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                    }
            )
    }
}
