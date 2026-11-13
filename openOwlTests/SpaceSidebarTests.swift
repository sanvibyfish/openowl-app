import Testing
import Foundation
@testable import openOwl

@Suite("SpaceSidebar rows")
struct SpaceSidebarTests {

    @Test func rows_homeFirstThenMainCheckoutsFollowedByTheirWorktrees() {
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

        #expect(rows.map(\.kind) == [.home, .mainCheckout, .worktree, .mainCheckout])
        #expect(rows.map(\.namespace) == [
            .freeTerminal(homeID), .project("root"), .project("wt"), .project("other")
        ])
        #expect(rows.map(\.title) == ["Home", "app", "dev/calm-vale", "site"])
        #expect(rows.map(\.meta) == [nil, "main", nil, nil])
        // The sidebar names a main checkout by its branch; the project name
        // only while the branch is unknown.
        #expect(rows.map(\.sidebarTitle) == ["Home", "main", "dev/calm-vale", "site"])
        #expect(rows[0].project == nil)
        #expect(rows[2].project?.id == "wt")
    }

    @Test func rows_withoutProjects_isOnlyHome() {
        let homeID = UUID()
        let rows = SpaceRow.rows(homeID: homeID, orderedProjects: [])
        #expect(rows.map(\.namespace) == [.freeTerminal(homeID)])
    }

    // MARK: - Sidebar model

    private let homeID = UUID()
    private let app = ProjectItem(path: "/Users/dev/app", name: "app", id: "app")
    private let appIdle = ProjectItem(path: "/w/app-idle", name: "app-idle", id: "app-idle", worktreeOf: "app", worktreeBranch: "dev/idle")
    private let appPicked = ProjectItem(path: "/w/app-picked", name: "app-picked", id: "app-picked", worktreeOf: "app", worktreeBranch: "dev/picked")
    private let site = ProjectItem(path: "/Users/dev/site", name: "site", id: "site")
    private let lib = ProjectItem(path: "/Users/dev/lib", name: "lib", id: "lib")
    private let libBusy = ProjectItem(path: "/w/lib-busy", name: "lib-busy", id: "lib-busy", worktreeOf: "lib", worktreeBranch: "dev/busy")

    private func model(selected: TerminalNamespace?, withTabs: Set<TerminalNamespace>) -> SpaceSidebarModel {
        SpaceSidebarModel(
            homeID: homeID,
            orderedProjects: [app, appIdle, appPicked, site, lib, libBusy],
            selected: selected,
            hasTabs: { withTabs.contains($0) }
        )
    }

    @Test func model_listsOnlyRepositoriesWithALiveCheckout() {
        let model = model(selected: .project("app-picked"), withTabs: [.project("app"), .project("lib-busy")])

        #expect(model.home.namespace == .freeTerminal(homeID))
        #expect(model.groups.map(\.repository.id) == ["app", "lib"])
        #expect(model.inactiveRepositories.map(\.id) == ["site"])
        // Live = has tabs or selected; the rest collapse, main checkout included.
        #expect(model.groups[0].live.map(\.namespace) == [.project("app"), .project("app-picked")])
        #expect(model.groups[0].collapsed.map(\.namespace) == [.project("app-idle")])
        #expect(model.groups[1].live.map(\.namespace) == [.project("lib-busy")])
        #expect(model.groups[1].collapsed.map(\.kind) == [.mainCheckout])
    }

    @Test func model_numbersHomeThenLiveCheckouts_notHeadersOrCollapsedRows() {
        let model = model(selected: .project("app-picked"), withTabs: [.project("app"), .project("lib-busy")])

        #expect(model.numberedSpaces.map(\.namespace) == [
            .freeTerminal(homeID), .project("app"), .project("app-picked"), .project("lib-busy")
        ])
    }

    @Test func model_checkoutDropsOutOnceItHasNoTabsAndIsNotSelected() {
        // ⌘W on the last tab of "app" leaves it without tabs and selects Home.
        let model = model(selected: .freeTerminal(homeID), withTabs: [])

        #expect(model.groups.isEmpty)
        #expect(model.inactiveRepositories.map(\.id) == ["app", "site", "lib"])
        #expect(model.numberedSpaces.map(\.namespace) == [.freeTerminal(homeID)])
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
