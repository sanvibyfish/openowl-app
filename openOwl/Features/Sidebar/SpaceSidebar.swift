import AppKit
import SwiftUI

/// One Space: Home (the free-terminal namespace), a repository's main
/// checkout, or one of its worktrees.
struct SpaceRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case home
        case mainCheckout
        case worktree
    }

    let kind: Kind
    let namespace: TerminalNamespace
    let title: String
    /// Current branch of a main checkout (the palette's hint).
    let meta: String?
    /// nil for Home.
    let project: ProjectItem?

    var id: TerminalNamespace { namespace }

    /// The sidebar names a main checkout by its branch, like a worktree; the
    /// project name only while the branch is unknown.
    var sidebarTitle: String {
        kind == .mainCheckout ? meta ?? title : title
    }

    /// Home first, then each main checkout followed by its worktrees
    /// (`ProjectStore.orderedProjectTabs` order).
    static func rows(homeID: UUID, orderedProjects: [ProjectItem]) -> [SpaceRow] {
        [home(homeID)] + orderedProjects.map(checkout)
    }

    static func home(_ homeID: UUID) -> SpaceRow {
        SpaceRow(kind: .home, namespace: .freeTerminal(homeID), title: "Home", meta: nil, project: nil)
    }

    static func checkout(_ project: ProjectItem) -> SpaceRow {
        project.isWorktree
            ? SpaceRow(
                kind: .worktree,
                namespace: .project(project.id),
                title: project.worktreeBranch ?? project.name,
                meta: nil,
                project: project
            )
            : SpaceRow(
                kind: .mainCheckout,
                namespace: .project(project.id),
                title: project.displayName,
                meta: project.lastBranch,
                project: project
            )
    }

    /// Spaces holding at least one pane a remote client is attached to.
    static func remoteNamespaces(
        remotePaneIDs: some Sequence<UUID>,
        locate: (UUID) -> TerminalNamespace?
    ) -> Set<TerminalNamespace> {
        Set(remotePaneIDs.compactMap(locate))
    }
}

/// What the sidebar lists: Home, then only the repositories with a live
/// checkout — one that has terminal tabs or is the selected Space. Under each
/// repository header its live checkouts are listed and the rest collapse
/// behind one "N more worktrees" row. The other repositories wait in the
/// "+" menu next to "Spaces".
struct SpaceSidebarModel: Equatable {
    struct Group: Identifiable, Equatable {
        let repository: ProjectItem
        /// Live checkouts, main checkout first.
        let live: [SpaceRow]
        /// Inactive checkouts behind the "N more worktrees" row.
        let collapsed: [SpaceRow]

        var id: String { repository.id }
    }

    let home: SpaceRow
    let groups: [Group]
    let inactiveRepositories: [ProjectItem]

    /// Home, then the live checkouts in sidebar order: the Spaces ⌃1–9
    /// number. Headers, "N more" rows and the checkouts behind them are not
    /// counted.
    var numberedSpaces: [SpaceRow] {
        [home] + groups.flatMap(\.live)
    }

    init(
        homeID: UUID,
        orderedProjects: [ProjectItem],
        selected: TerminalNamespace?,
        hasTabs: (TerminalNamespace) -> Bool
    ) {
        // `orderedProjects` lists each repository's main checkout before its worktrees.
        var repositories: [(repository: ProjectItem, checkouts: [SpaceRow])] = []
        for project in orderedProjects {
            if project.isWorktree {
                repositories[repositories.count - 1].checkouts.append(.checkout(project))
            } else {
                repositories.append((project, [.checkout(project)]))
            }
        }

        func isLive(_ row: SpaceRow) -> Bool {
            hasTabs(row.namespace) || row.namespace == selected
        }
        var groups: [Group] = []
        var inactive: [ProjectItem] = []
        for (repository, checkouts) in repositories {
            let live = checkouts.filter(isLive)
            if live.isEmpty {
                inactive.append(repository)
            } else {
                groups.append(Group(repository: repository, live: live, collapsed: checkouts.filter { !isLive($0) }))
            }
        }

        self.home = SpaceRow.home(homeID)
        self.groups = groups
        self.inactiveRepositories = inactive
    }

    @MainActor
    static func current(projects: ProjectStore, workspace: TerminalWorkspaceStore) -> SpaceSidebarModel {
        SpaceSidebarModel(
            homeID: projects.freeTerminalID,
            orderedProjects: projects.orderedProjectTabs,
            selected: projects.activeKind,
            hasTabs: workspace.hasTabs(for:)
        )
    }
}

/// Left sidebar (REQ-011): header with the traffic lights, the Spaces list
/// (Home, then repository headers over their checkouts) and Settings /
/// Remote access at the bottom. Resizable from its right edge.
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
    @State private var showAddMenu = false
    /// Repositories whose "N more worktrees" row is open; session only.
    @State private var expandedRepositories: Set<String> = []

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
            SidebarIconButton(systemImage: "plus", help: "Open Project") {
                showAddMenu.toggle()
            }
            .popover(isPresented: $showAddMenu, arrowEdge: .bottom) {
                AddProjectPopover(
                    inactiveRepositories: model.inactiveRepositories,
                    onOpenFolder: {
                        showAddMenu = false
                        projectStore.openProjectPicker()
                    },
                    onActivate: { id in
                        showAddMenu = false
                        projectStore.activate(.project(id))
                    }
                )
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    // MARK: - Spaces

    private var model: SpaceSidebarModel {
        .current(projects: projectStore, workspace: workspace)
    }

    private var spacesList: some View {
        let model = model
        let remote = SpaceRow.remoteNamespaces(
            remotePaneIDs: ghosttyManager.remoteOwners.keys,
            locate: { workspace.location(of: $0)?.namespace }
        )
        return ScrollView(.vertical) {
            VStack(spacing: 2) {
                spaceRow(model.home, remote: remote)
                ForEach(model.groups) { group in
                    let repository = group.repository
                    RepositoryHeader(
                        repository: repository,
                        isBusy: projectStore.isCreatingWorktree(rootID: repository.id),
                        canCreateWorktree: canCreateWorktree(repository),
                        onCreateWorktree: { createWorktree(repository) }
                    )
                    .padding(.top, 6)
                    .contextMenu { repositoryMenu(repository) }
                    ForEach(group.live) { row in
                        spaceRow(row, remote: remote)
                    }
                    if !group.collapsed.isEmpty {
                        let isExpanded = expandedRepositories.contains(repository.id)
                        MoreWorktreesRow(count: group.collapsed.count, isExpanded: isExpanded) {
                            if isExpanded {
                                expandedRepositories.remove(repository.id)
                            } else {
                                expandedRepositories.insert(repository.id)
                            }
                        }
                        if isExpanded {
                            ForEach(group.collapsed) { row in
                                spaceRow(row, remote: remote)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .animation(AppMotion.selection.animation(reduceMotion: reduceMotion), value: projectStore.activeKind)
        }
        .frame(maxHeight: .infinity)
    }

    private func spaceRow(_ row: SpaceRow, remote: Set<TerminalNamespace>) -> some View {
        SpaceRowView(
            row: row,
            isSelected: projectStore.activeKind == row.namespace,
            isRemote: remote.contains(row.namespace),
            selection: selection,
            action: { projectStore.activate(row.namespace) }
        )
        .contextMenu { checkoutMenu(for: row) }
    }

    private func canCreateWorktree(_ repository: ProjectItem) -> Bool {
        repository.branchPrefix != nil && !projectStore.isCreatingWorktree(rootID: repository.id)
    }

    private func createWorktree(_ repository: ProjectItem) {
        Task { await createWorktreeReportingFailure(for: repository, in: projectStore) }
    }

    @ViewBuilder
    private func repositoryMenu(_ repository: ProjectItem) -> some View {
        Button("Create Worktree") { createWorktree(repository) }
            .disabled(!canCreateWorktree(repository))
        Divider()
        pathActions(repository)
        Divider()
        Button("Remove Project", role: .destructive) {
            projectStore.removeProject(id: repository.id)
        }
    }

    @ViewBuilder
    private func checkoutMenu(for row: SpaceRow) -> some View {
        if let project = row.project {
            if row.kind == .worktree {
                Button("Rename Branch…") { promptRenameWorktree(project, in: projectStore) }
                Divider()
            }
            pathActions(project)
            if row.kind == .worktree {
                Divider()
                let isArchiving = projectStore.isArchivingWorktree(id: project.id)
                Button(isArchiving ? "Archiving..." : "Archive Worktree", role: .destructive) {
                    Task { await WorktreeArchive.archive(wt: project, projectStore: projectStore) }
                }
                .disabled(isArchiving)
            }
        }
    }

    @ViewBuilder
    private func pathActions(_ project: ProjectItem) -> some View {
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(project.path, forType: .string)
        }
        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([project.url])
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

/// Group title for a repository: not a Space, so not selectable. The "+"
/// (Create Worktree) shows on hover, a spinner while a worktree is created.
private struct RepositoryHeader: View {
    let repository: ProjectItem
    let isBusy: Bool
    let canCreateWorktree: Bool
    let onCreateWorktree: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            SpaceMonogram(
                letter: SpaceMonogram.letter(for: repository.displayName),
                tint: SpaceMonogram.tint(for: repository.displayName)
            )
            Text(repository.displayName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.textMuted)
                .lineLimit(1)
            Spacer(minLength: 4)
            if isBusy {
                ProgressView()
                    .controlSize(.mini)
            } else if hovering {
                SidebarIconButton(systemImage: "plus", help: "Create Worktree", action: onCreateWorktree)
                    .disabled(!canCreateWorktree)
            }
        }
        .padding(.leading, 8)
        .frame(height: 28)
        .contentShape(Rectangle())
        .help(repository.path)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SpaceRowView: View {
    let row: SpaceRow
    let isSelected: Bool
    let isRemote: Bool
    let selection: Namespace.ID
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                glyph
                Text(row.sidebarTitle)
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
                if row.kind == .mainCheckout {
                    Text("main")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppPalette.textFaint)
                }
            }
            .padding(.leading, row.kind == .home ? 8 : 34)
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
        case .mainCheckout:
            checkoutIcon("house")
        case .worktree:
            checkoutIcon("arrow.triangle.branch")
        }
    }

    private func checkoutIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 12))
            .foregroundStyle(isSelected ? AppPalette.textPrimary : AppPalette.textFaint)
            .frame(width: 14, height: 14)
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

/// Faint row standing in for a repository's inactive checkouts; expands
/// them inline.
private struct MoreWorktreesRow: View {
    let count: Int
    let isExpanded: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AppPalette.textFaint)
                    .frame(width: 14, height: 14)
                Text(count == 1 ? "1 more worktree" : "\(count) more worktrees")
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.textFaint)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 34)
            .padding(.trailing, 10)
            .frame(height: 26)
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

/// "+" next to "Spaces": open a folder, or bring back a repository the
/// sidebar is not listing.
private struct AddProjectPopover: View {
    let inactiveRepositories: [ProjectItem]
    let onOpenFolder: () -> Void
    let onActivate: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpenFolder) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 18)
                    Text("Open Folder…")
                        .font(AppFonts.body)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AppPalette.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !inactiveRepositories.isEmpty {
                Rectangle()
                    .fill(AppPalette.divider)
                    .frame(height: 1)
                    .padding(.vertical, 2)

                Text("Inactive")
                    .font(AppFonts.sectionHeader)
                    .foregroundStyle(AppPalette.textFaint)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(inactiveRepositories) { repository in
                            Button {
                                onActivate(repository.id)
                            } label: {
                                HStack(spacing: 8) {
                                    SpaceMonogram(
                                        letter: SpaceMonogram.letter(for: repository.displayName),
                                        tint: SpaceMonogram.tint(for: repository.displayName)
                                    )
                                    Text(repository.displayName)
                                        .font(AppFonts.body)
                                        .foregroundStyle(AppPalette.textPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(repository.path)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 220)
    }
}

struct SpaceMonogram: View {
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
