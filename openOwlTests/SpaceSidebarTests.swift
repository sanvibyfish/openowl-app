import Testing
import Foundation
@testable import openOwl

@Suite("SpaceSidebar rows")
struct SpaceSidebarTests {

    @Test func rows_homeFirstThenRootsFollowedByTheirWorktrees() {
        let homeID = UUID()
        var root = ProjectItem(path: "/Users/dev/app", name: "app", id: "root")
        root.lastBranch = "main"
        let worktree = ProjectItem(
            path: "/Users/dev/.openowl/app/calm-vale",
            name: "calm-vale",
            id: "wt",
            worktreeOf: "root",
            worktreeBranch: "dev/calm-vale"
        )
        let other = ProjectItem(path: "/Users/dev/site", name: "site", id: "other")

        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: [root, worktree, other])

        #expect(rows.map(\.kind) == [.home, .project, .worktree, .project])
        #expect(rows.map(\.namespace) == [
            .freeTerminal(homeID), .project("root"), .project("wt"), .project("other")
        ])
        #expect(rows.map(\.title) == ["Home", "app", "dev/calm-vale", "site"])
        #expect(rows.map(\.meta) == [nil, "main", nil, nil])
        #expect(rows[0].project == nil)
        #expect(rows[2].project?.id == "wt")
    }

    @Test func rows_withoutProjects_isOnlyHome() {
        let homeID = UUID()
        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: [])
        #expect(rows.map(\.namespace) == [.freeTerminal(homeID)])
    }

    @Test @MainActor func remoteNamespaces_mapsRemotePanesToTheirSpace() {
        let store = TerminalWorkspaceStore()
        let homeNS: TerminalNamespace = .freeTerminal(UUID())
        let projectNS: TerminalNamespace = .project("proj-A")
        let idleNS: TerminalNamespace = .project("proj-B")
        _ = store.newTab(for: homeNS)
        _ = store.newTab(for: projectNS)
        _ = store.newTab(for: idleNS)
        let homePane = store.paneInfos(for: homeNS)[0].paneID
        let projectPane = store.paneInfos(for: projectNS)[0].paneID

        let remote = SpaceRow.remoteNamespaces(
            remotePaneIDs: [homePane, projectPane, UUID()],
            locate: { store.location(of: $0)?.namespace }
        )

        #expect(remote == [homeNS, projectNS])
    }
}
