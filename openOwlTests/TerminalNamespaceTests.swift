import Testing
import Foundation
@testable import openOwl

@Suite("TerminalWorkspaceStore Namespace")
struct TerminalNamespaceTests {

    // MARK: - newTab(for:)

    @Test @MainActor func newTab_forProjectNamespace_associatesTabWithProject() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        _ = store.newTab(for: projectNS)

        #expect(store.paneInfos(for: projectNS).count == 1)
        #expect(store.paneInfos(for: .freeTerminal(UUID())).isEmpty)
    }

    @Test @MainActor func newTab_forFreeTerminalNamespace_associatesTabWithFreeTerminal() {
        let store = TerminalWorkspaceStore()
        let termID = UUID()
        let termNS: TerminalNamespace = .freeTerminal(termID)
        _ = store.newTab(for: termNS)

        #expect(store.paneInfos(for: termNS).count == 1)
        #expect(store.paneInfos(for: .project("any-project")).isEmpty)
    }

    @Test @MainActor func newTab_acrossNamespaces_isolatesPanes() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        _ = store.newTab(for: projectNS)
        _ = store.newTab(for: projectNS)
        _ = store.newTab(for: termNS)

        #expect(store.paneInfos(for: projectNS).count == 2)
        #expect(store.paneInfos(for: termNS).count == 1)
    }

    // MARK: - ⌘T / "+" (newTab() in the active Space)

    /// Every Space has a tab row (REQ-011): ⌘T and "+" call `newTab()` with no
    /// namespace, which must land in the active project and show in its row.
    @Test @MainActor func newTab_inProjectNamespace_addsVisibleActiveTab() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let homeNS: TerminalNamespace = .freeTerminal(UUID())
        store.switchNamespace(homeNS)
        store.switchNamespace(projectNS)
        #expect(store.visibleTabs.count == 1)

        let tabID = store.newTab()

        #expect(store.namespace(forTabID: tabID) == projectNS)
        #expect(store.visibleTabs.map(\.id).last == tabID)
        #expect(store.visibleTabs.count == 2)
        #expect(store.activeTabID == tabID)
        #expect(store.paneInfos(for: homeNS).count == 1)
    }

    /// Tab chip and card header name the focused pane, not whichever pane
    /// reported a title last.
    @Test @MainActor func displayTitle_followsFocusedPane() {
        let store = TerminalWorkspaceStore()
        store.switchNamespace(.project("proj-A"))
        #expect(store.displayTitle(for: store.visibleTabs[0]) == "Tab 1")

        let firstPane = store.visibleTabs[0].focusedPaneID!
        let secondPane = store.split(paneID: firstPane, direction: .right)!
        store.updateTitle(for: firstPane, title: "vim")
        store.updateTitle(for: secondPane, title: "htop")
        #expect(store.displayTitle(for: store.visibleTabs[0]) == "htop")

        store.focusPane(firstPane)
        #expect(store.displayTitle(for: store.visibleTabs[0]) == "vim")
    }

    // MARK: - switchNamespace

    @Test @MainActor func switchNamespace_seedsInitialTabIfEmpty() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        #expect(store.paneInfos(for: projectNS).isEmpty)

        store.switchNamespace(projectNS)

        #expect(store.paneInfos(for: projectNS).count == 1)
        #expect(store.activeNamespace == projectNS)
    }

    @Test @MainActor func switchNamespace_keepsExistingTabsIntact() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        store.switchNamespace(projectNS)
        let projectPanesAfterSeed = store.paneInfos(for: projectNS)

        store.switchNamespace(termNS)
        store.switchNamespace(projectNS)

        let projectPanesAfterReturn = store.paneInfos(for: projectNS)
        #expect(projectPanesAfterReturn.count == projectPanesAfterSeed.count)
    }

    @Test @MainActor func switchNamespace_returnsToLastActiveTab() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        store.switchNamespace(projectNS)
        let secondTab = store.newTab(for: projectNS)
        store.selectTab(id: secondTab)
        #expect(store.activeTabID == secondTab)

        store.switchNamespace(termNS)
        store.switchNamespace(projectNS)

        #expect(store.activeTabID == secondTab)
    }

    @Test @MainActor func switchNamespace_fallsBackToFirstTabWhenRememberedTabClosed() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        store.switchNamespace(projectNS)
        let firstTab = store.activeTabID
        let secondTab = store.newTab(for: projectNS)
        store.selectTab(id: secondTab)

        store.switchNamespace(termNS)
        _ = store.closeTab(id: secondTab)
        store.switchNamespace(projectNS)

        #expect(store.activeTabID == firstTab)
    }

    /// Closing a project's last tab leaves it with none — that's the signal the
    /// sidebar reads to show the project as inactive. It must not hand the
    /// active slot to a different namespace's tab either: the didSet would then
    /// record that tab as the other namespace's remembered position.
    @Test @MainActor func closeCurrent_emptiesProjectWithoutTouchingOtherNamespace() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        store.switchNamespace(termNS)
        _ = store.newTab(for: termNS)
        let termTab2 = store.newTab(for: termNS)
        store.selectTab(id: termTab2)

        // Project A gets exactly one tab, then closes it.
        store.switchNamespace(projectNS)
        #expect(store.visibleTabs.count == 1)
        #expect(store.closeCurrent(approveProjectDeactivation: { true }) == .projectEmptied)

        // No replacement tab: the project now reads as inactive.
        #expect(store.hasTabs(for: projectNS) == false)
        #expect(store.activeTabID == nil)

        // termNS's remembered position survived untouched.
        store.switchNamespace(termNS)
        #expect(store.activeTabID == termTab2)
    }

    /// A project with several tabs closes them one at a time; only the last one
    /// empties the namespace.
    @Test @MainActor func closeCurrent_removesOneProjectTabAtATime() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")

        store.switchNamespace(projectNS)
        _ = store.newTab(for: projectNS)
        #expect(store.visibleTabs.count == 2)

        #expect(store.closeCurrent(approveProjectDeactivation: { true }) == .none)
        #expect(store.visibleTabs.count == 1)
        #expect(store.hasTabs(for: projectNS))

        #expect(store.closeCurrent(approveProjectDeactivation: { true }) == .projectEmptied)
        #expect(store.hasTabs(for: projectNS) == false)
    }

    /// Free terminals keep the ghostty rule — their last tab closes the window
    /// rather than emptying the namespace.
    @Test @MainActor func closeCurrent_lastFreeTerminalTabClosesWindow() {
        let store = TerminalWorkspaceStore()
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        store.switchNamespace(termNS)
        #expect(store.visibleTabs.count == 1)

        #expect(store.closeCurrent(approveProjectDeactivation: { true }) == .closeWindow)
        #expect(store.hasTabs(for: termNS))
    }

    @Test @MainActor func closeCurrent_vetoedProjectDeactivationKeepsLastTerminal() {
        let projectStore = makeIsolatedProjectStore()
        let projectID = "test-close-veto-project-\(UUID().uuidString)"
        projectStore.activeProjectID = projectID
        let freeTerminalID = projectStore.freeTerminalID
        let approverID = UUID()
        projectStore.registerActiveContextChangeApprover(id: approverID) { false }

        let store = TerminalWorkspaceStore()
        let namespace: TerminalNamespace = .project(projectID)
        store.switchNamespace(namespace)
        let activeTabID = store.activeTabID
        var destroyedPaneIDs: [UUID] = []
        store.destroyPaneHandler = { destroyedPaneIDs.append($0) }

        let action = store.closeCurrent(approveProjectDeactivation: {
            projectStore.activate(.freeTerminal(freeTerminalID))
        })

        #expect(action == .none)
        #expect(projectStore.activeProjectID == projectID)
        #expect(store.activeTabID == activeTabID)
        #expect(store.hasTabs(for: namespace))
        #expect(destroyedPaneIDs.isEmpty)
    }

    @Test @MainActor func closeCurrent_approvedProjectDeactivationCommitsBothStores() {
        let projectStore = makeIsolatedProjectStore()
        let projectID = "test-close-approved-project-\(UUID().uuidString)"
        projectStore.activeProjectID = projectID
        let freeTerminalID = projectStore.freeTerminalID

        let store = TerminalWorkspaceStore()
        let namespace: TerminalNamespace = .project(projectID)
        store.switchNamespace(namespace)

        let action = store.closeCurrent(approveProjectDeactivation: {
            projectStore.activate(.freeTerminal(freeTerminalID))
        })

        #expect(action == .projectEmptied)
        #expect(projectStore.activeFreeTerminalID == freeTerminalID)
        #expect(!store.hasTabs(for: namespace))
        #expect(store.activeTabID == nil)
    }

    @Test @MainActor func switchNamespace_visibleTabsReflectActive() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        _ = store.newTab(for: projectNS)
        _ = store.newTab(for: projectNS)
        _ = store.newTab(for: termNS)

        store.switchNamespace(projectNS)
        #expect(store.visibleTabs.count == 2)

        store.switchNamespace(termNS)
        #expect(store.visibleTabs.count == 1)
    }

    @Test @MainActor func switchNamespace_sameNamespace_preservesActiveTab() {
        // Regression: typing in a non-first tab fired updatePanePwd ->
        // onContextDidChange -> syncActiveProjectContext -> switchNamespace,
        // which unconditionally reset activeTabID to the first tab in the
        // namespace. The user's selection of a later tab must survive
        // re-entering the same namespace.
        let store = TerminalWorkspaceStore()
        let termNS: TerminalNamespace = .freeTerminal(UUID())
        _ = store.newTab(for: termNS)
        let tab2 = store.newTab(for: termNS)

        store.switchNamespace(termNS)
        store.selectTab(id: tab2)
        #expect(store.activeTabID == tab2)

        store.switchNamespace(termNS)
        #expect(store.activeTabID == tab2)
    }

    @Test @MainActor func switchNamespace_differentNamespace_adoptsThatNamespacesTab() {
        // The same-namespace guard must not block legitimate cross-namespace
        // switches: when activeTabID belongs to a different namespace, a tab
        // from the incoming namespace has to take over. Which one is the
        // namespace's last-active tab, not unconditionally its first.
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        let termNS: TerminalNamespace = .freeTerminal(UUID())

        let projectTab = store.newTab(for: projectNS)
        _ = store.newTab(for: termNS)
        let termTab2 = store.newTab(for: termNS)

        store.switchNamespace(projectNS)
        #expect(store.activeTabID == projectTab)

        store.switchNamespace(termNS)
        #expect(store.activeTabID == termTab2)
    }

    @Test @MainActor func switchNamespace_nil_clearsActive() {
        let store = TerminalWorkspaceStore()
        let projectNS: TerminalNamespace = .project("proj-A")
        store.switchNamespace(projectNS)
        #expect(store.activeNamespace != nil)

        store.switchNamespace(nil)
        #expect(store.activeNamespace == nil)
    }

    // MARK: - switchProject (legacy shim)

    @Test @MainActor func switchProject_id_sameAsSwitchNamespaceProject() {
        let store = TerminalWorkspaceStore()
        store.switchProject("proj-A")

        #expect(store.activeNamespace == .project("proj-A"))
        #expect(store.activeProjectID == "proj-A")
    }

    @Test @MainActor func switchProject_nil_clearsActiveNamespace() {
        let store = TerminalWorkspaceStore()
        store.switchProject("proj-A")
        store.switchProject(nil)

        #expect(store.activeNamespace == nil)
        #expect(store.activeProjectID == nil)
    }

    // MARK: - activeProjectID convenience

    @Test @MainActor func activeProjectID_isNilWhenFreeTerminalActive() {
        let store = TerminalWorkspaceStore()
        store.switchNamespace(.freeTerminal(UUID()))

        #expect(store.activeProjectID == nil)
    }

    // MARK: - Pane focus routing

    @Test @MainActor func focusPane_recordsAppKitFocusWithoutRequestingItAgain() {
        let store = TerminalWorkspaceStore()
        store.ensureInitialTab()
        let paneID = store.activeFocusedPaneID!
        var focusRequests: [UUID] = []
        store.focusPaneHandler = { focusRequests.append($0) }

        store.focusPane(paneID)

        #expect(store.activeFocusedPaneID == paneID)
        #expect(focusRequests.isEmpty)
    }

    @Test @MainActor func selectPane_inActiveNamespace_requestsFirstResponderExactlyOnce() {
        let store = TerminalWorkspaceStore()
        let namespace: TerminalNamespace = .project("proj-A")
        let tabID = store.newTab(for: namespace)
        store.switchNamespace(namespace)
        let paneID = store.tabs.first(where: { $0.id == tabID })!.splitTree.firstPaneID!
        var focusRequests: [UUID] = []
        store.focusPaneHandler = { focusRequests.append($0) }

        store.selectPane(paneID, in: namespace)

        #expect(store.activeFocusedPaneID == paneID)
        #expect(focusRequests == [paneID])
    }

    @Test @MainActor func selectPane_inNamespace_switchesBeforeRequestingFocus() {
        let store = TerminalWorkspaceStore()
        let sourceNamespace: TerminalNamespace = .project("proj-A")
        let targetNamespace: TerminalNamespace = .project("proj-B")
        _ = store.newTab(for: sourceNamespace)
        let targetTabID = store.newTab(for: targetNamespace)
        let targetPaneID = store.tabs.first(where: { $0.id == targetTabID })!.splitTree.firstPaneID!
        store.switchNamespace(sourceNamespace)
        var focusRequests: [UUID] = []
        store.focusPaneHandler = { focusRequests.append($0) }

        store.selectPane(targetPaneID, in: targetNamespace)

        #expect(store.activeNamespace == targetNamespace)
        #expect(store.activeTabID == targetTabID)
        #expect(store.activeFocusedPaneID == targetPaneID)
        #expect(focusRequests == [targetPaneID])
    }

    // MARK: - hasTabs(for:) — sidebar inactive grouping

    @Test @MainActor func hasTabs_emptyStore_returnsFalse() {
        let store = TerminalWorkspaceStore()
        #expect(store.hasTabs(for: .project("proj-A")) == false)
    }

    @Test @MainActor func hasTabs_afterNewTab_returnsTrueForThatNamespaceOnly() {
        let store = TerminalWorkspaceStore()
        _ = store.newTab(for: .project("proj-A"))

        #expect(store.hasTabs(for: .project("proj-A")) == true)
        #expect(store.hasTabs(for: .project("proj-B")) == false)
        #expect(store.hasTabs(for: .freeTerminal(UUID())) == false)
    }

    @Test @MainActor func hasTabs_freeTerminalNamespace_isIsolated() {
        let store = TerminalWorkspaceStore()
        let termID = UUID()
        _ = store.newTab(for: .freeTerminal(termID))

        #expect(store.hasTabs(for: .freeTerminal(termID)) == true)
        #expect(store.hasTabs(for: .freeTerminal(UUID())) == false)
        #expect(store.hasTabs(for: .project("proj-A")) == false)
    }

    // MARK: - closeTabs(in:)

    /// A removed Space's panes go through `destroyPaneHandler`, which is where
    /// the host drops their agent status (REQ-005 §4.1).
    @Test @MainActor func closeTabs_destroysEveryPaneOfThatNamespaceOnly() {
        let store = TerminalWorkspaceStore()
        let removed: TerminalNamespace = .project("proj-A")
        let kept: TerminalNamespace = .project("proj-B")
        store.switchNamespace(kept)
        store.switchNamespace(removed)
        let firstPane = store.visibleTabs[0].focusedPaneID!
        let splitPane = store.split(paneID: firstPane, direction: .right)!
        let secondTab = store.newTab(for: removed)
        let keptPanes = store.paneInfos(for: kept).map(\.paneID)
        let removedPanes = store.paneInfos(for: removed).map(\.paneID)
        var destroyed: [UUID] = []
        store.destroyPaneHandler = { destroyed.append($0) }

        store.closeTabs(in: removed)

        #expect(Set(destroyed) == Set(removedPanes))
        #expect(Set(removedPanes).isSuperset(of: [firstPane, splitPane]))
        #expect(removedPanes.count == 3)
        #expect(store.namespace(forTabID: secondTab) == nil)
        #expect(!store.hasTabs(for: removed))
        #expect(store.paneInfos(for: kept).map(\.paneID) == keptPanes)
        #expect(removedPanes.allSatisfy { store.location(of: $0) == nil })
    }
}
