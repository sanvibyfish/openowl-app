import Testing
import Foundation
@testable import openOwl

@Suite("InspectorStore")
struct InspectorStoreTests {
    private static let keyExpanded = "openowl.rightDock.isExpanded"
    private static let keyActiveTab = "openowl.rightDock.activeTab"
    private static let keyWidth = "openowl.rightDock.width"
    private static let keyFilesShowsEditor = "openowl.rightDock.files.showsEditor"
    private static let keyFilesShowsTree = "openowl.rightDock.files.showsTree"
    private static let keyGitShowsDiff = "openowl.rightDock.git.showsDiff"

    private static func clearDefaults() {
        UserDefaults.standard.removeObject(forKey: keyExpanded)
        UserDefaults.standard.removeObject(forKey: keyActiveTab)
        UserDefaults.standard.removeObject(forKey: keyWidth)
        UserDefaults.standard.removeObject(forKey: keyFilesShowsEditor)
        UserDefaults.standard.removeObject(forKey: keyFilesShowsTree)
        UserDefaults.standard.removeObject(forKey: keyGitShowsDiff)
    }

    // MARK: - init / defaults

    @Test @MainActor func init_defaultsToCollapsed() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.isExpanded == false)
        Self.clearDefaults()
    }

    @Test @MainActor func init_defaultsToChangesTab() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.activeTab == .changes)
        Self.clearDefaults()
    }

    @Test @MainActor func init_defaultWidthIs340() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.width == 340)
        Self.clearDefaults()
    }

    @Test @MainActor func init_clampsPersistedWidthIntoRange() {
        Self.clearDefaults()
        UserDefaults.standard.set(900.0, forKey: Self.keyWidth)
        #expect(InspectorStore().width == 560)

        UserDefaults.standard.set(120.0, forKey: Self.keyWidth)
        #expect(InspectorStore().width == 280)
        Self.clearDefaults()
    }

    /// Before REQ-011 the Changes tab was persisted as "git".
    @Test @MainActor func init_migratesGitRawValueToChanges() {
        Self.clearDefaults()
        UserDefaults.standard.set("git", forKey: Self.keyActiveTab)

        let store = InspectorStore()
        #expect(store.activeTab == .changes)

        store.activeTab = .files
        store.activeTab = .changes
        #expect(UserDefaults.standard.string(forKey: Self.keyActiveTab) == "changes")
        Self.clearDefaults()
    }

    @Test @MainActor func init_isFullscreenDefaultsFalse() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.isFullscreen == false)
        Self.clearDefaults()
    }

    // MARK: - toggle(tab:)

    @Test @MainActor func toggle_whenCollapsed_expandsAndSetsTab() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.isExpanded == false)

        store.toggle(.files)
        #expect(store.isExpanded == true)
        #expect(store.activeTab == .files)
        Self.clearDefaults()
    }

    @Test @MainActor func toggle_whenExpandedAndSameTab_collapses() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)
        #expect(store.isExpanded == true)

        store.toggle(.changes)
        #expect(store.isExpanded == false)
        #expect(store.activeTab == .changes)
        Self.clearDefaults()
    }

    @Test @MainActor func toggle_whenExpandedAndDifferentTab_switchesTab() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.files)

        store.toggle(.changes)
        #expect(store.isExpanded == true)
        #expect(store.activeTab == .changes)
        Self.clearDefaults()
    }

    // MARK: - expand

    @Test @MainActor func expand_setsTabAndOpens() {
        Self.clearDefaults()
        let store = InspectorStore()

        store.expand(tab: .files)
        #expect(store.isExpanded == true)
        #expect(store.activeTab == .files)
        Self.clearDefaults()
    }

    // MARK: - persistence

    @Test @MainActor func isExpanded_persistsToDefaults() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.isExpanded = true

        let saved = UserDefaults.standard.object(forKey: Self.keyExpanded) as? Bool
        #expect(saved == true)
        Self.clearDefaults()
    }

    @Test @MainActor func activeTab_persistsToDefaults() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files

        let saved = UserDefaults.standard.string(forKey: Self.keyActiveTab)
        #expect(saved == InspectorTab.files.rawValue)
        Self.clearDefaults()
    }

    @Test @MainActor func width_persistsToDefaults() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.width = 500

        let saved = UserDefaults.standard.object(forKey: Self.keyWidth) as? Double
        #expect(saved == 500)
        Self.clearDefaults()
    }

    @Test @MainActor func init_restoresSavedValues() {
        UserDefaults.standard.set(true, forKey: Self.keyExpanded)
        UserDefaults.standard.set(InspectorTab.files.rawValue, forKey: Self.keyActiveTab)
        UserDefaults.standard.set(450.0, forKey: Self.keyWidth)

        let store = InspectorStore()
        #expect(store.isExpanded == true)
        #expect(store.activeTab == .files)
        #expect(store.width == 450)
        Self.clearDefaults()
    }

    @Test @MainActor func init_invalidTab_fallsBackToChanges() {
        Self.clearDefaults()
        UserDefaults.standard.set("invalid", forKey: Self.keyActiveTab)

        let store = InspectorStore()
        #expect(store.activeTab == .changes)
        Self.clearDefaults()
    }

    // MARK: - isFullscreen

    @Test @MainActor func toggleFullscreen_doesNothingWhenCollapsed() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.isExpanded == false)

        store.toggleFullscreen()
        #expect(store.isFullscreen == false)
        Self.clearDefaults()
    }

    @Test @MainActor func toggleFullscreen_togglesWhenExpanded() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)

        store.toggleFullscreen()
        #expect(store.isFullscreen == true)

        store.toggleFullscreen()
        #expect(store.isFullscreen == false)
        Self.clearDefaults()
    }

    @Test @MainActor func collapsing_resetsFullscreen() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)
        store.toggleFullscreen()
        #expect(store.isFullscreen == true)

        store.isExpanded = false
        #expect(store.isFullscreen == false)
        Self.clearDefaults()
    }

    @Test @MainActor func toggleSameTab_collapsesAndResetsFullscreen() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)
        store.toggleFullscreen()
        #expect(store.isFullscreen == true)

        store.toggle(.changes)
        #expect(store.isExpanded == false)
        #expect(store.isFullscreen == false)
        Self.clearDefaults()
    }

    @Test @MainActor func isFullscreen_notPersisted() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)
        store.toggleFullscreen()
        #expect(store.isFullscreen == true)

        let store2 = InspectorStore()
        #expect(store2.isFullscreen == false)
        Self.clearDefaults()
    }

    // MARK: - setWidth(_:hostWidth:)

    @Test @MainActor func setWidth_clampsToDetailMin() {
        Self.clearDefaults()
        let store = InspectorStore()
        // Detail visible → floor is minWidthWithDetail, not the list-only min.
        store.activeTab = .changes
        store.gitShowsDiff = true
        store.setWidth(100, hostWidth: 2000)
        #expect(store.width == InspectorStore.minWidthWithDetail)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_clampsToListMinWhenDetailHidden() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = false
        store.setWidth(100, hostWidth: 2000)
        #expect(store.width == 280)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_listOnlyStopsAt560() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = false

        store.setWidth(2000, hostWidth: 2000)
        #expect(store.width == 560)
        Self.clearDefaults()
    }

    /// Interim until T4 / T5: with the editor / diff inside, the panel may
    /// grow to the host cap like the old dock.
    @Test @MainActor func setWidth_detailStopsAtHostCap() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true

        store.setWidth(2000, hostWidth: 1200)
        #expect(abs(store.width - 660) < 0.001) // 1200 * 0.55
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_normalRange() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = false

        store.setWidth(400, hostWidth: 2000)
        #expect(store.width == 400)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_handlesMaxBelowMin() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true

        store.setWidth(500, hostWidth: 100)
        #expect(store.width == InspectorStore.minWidthWithDetail)
        Self.clearDefaults()
    }

    // MARK: - Detail toggles (filesShowsEditor / gitShowsDiff)

    @Test @MainActor func filesShowsEditor_defaultsTrue() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.filesShowsEditor == true)
        Self.clearDefaults()
    }

    @Test @MainActor func gitShowsDiff_defaultsTrue() {
        Self.clearDefaults()
        let store = InspectorStore()
        #expect(store.gitShowsDiff == true)
        Self.clearDefaults()
    }

    @Test @MainActor func filesShowsEditor_persists() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.filesShowsEditor = false

        let saved = UserDefaults.standard.object(forKey: Self.keyFilesShowsEditor) as? Bool
        #expect(saved == false)
        Self.clearDefaults()
    }

    @Test @MainActor func gitShowsDiff_persists() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.gitShowsDiff = false

        let saved = UserDefaults.standard.object(forKey: Self.keyGitShowsDiff) as? Bool
        #expect(saved == false)
        Self.clearDefaults()
    }

    @Test @MainActor func init_restoresDetailToggles() {
        UserDefaults.standard.set(false, forKey: Self.keyFilesShowsEditor)
        UserDefaults.standard.set(false, forKey: Self.keyGitShowsDiff)

        let store = InspectorStore()
        #expect(store.filesShowsEditor == false)
        #expect(store.gitShowsDiff == false)
        Self.clearDefaults()
    }

    @Test @MainActor func showsDetailForActiveTab_followsCurrentTab() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.filesShowsEditor = false
        store.gitShowsDiff = true

        store.activeTab = .files
        #expect(store.showsDetailForActiveTab == false)
        store.activeTab = .changes
        #expect(store.showsDetailForActiveTab == true)
        Self.clearDefaults()
    }

    // MARK: - effectiveWidth

    @Test @MainActor func effectiveWidth_normalReturnsStoreWidth() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true
        store.width = 560

        let w = store.effectiveWidth(hostWidth: 1200)
        #expect(w == 560)
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_floorsBelowDetailMin() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true
        store.width = 320 // below minWidthWithDetail

        let w = store.effectiveWidth(hostWidth: 1200)
        #expect(w == InspectorStore.minWidthWithDetail)
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_normalClampsPersistedWidthToCurrentHost() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true
        store.width = 1000

        // Literal, not maxNormalWidth(hostWidth:) — deriving the expectation
        // from the code under test would pass for any maxWidthFraction.
        // Tolerance because 900 * 0.55 lands on 495.00000000000006.
        let w = store.effectiveWidth(hostWidth: 900)
        #expect(abs(w - 495) < 0.001)
        Self.clearDefaults()
    }

    /// The detail floor must not push the dock past what the window allows.
    /// Without the outer `min`, this returns 520 and the panel overflows.
    @Test @MainActor func effectiveWidth_hostCapBeatsDetailFloor() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .changes
        store.gitShowsDiff = true
        store.width = 320

        let w = store.effectiveWidth(hostWidth: 800)
        #expect(abs(w - 440) < 0.001) // 800 * 0.55, below minWidthWithDetail (520)
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_listOnlyReturnsStoreWidth() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files
        store.filesShowsEditor = false
        store.width = 480

        let w = store.effectiveWidth(hostWidth: 1200)
        #expect(w == 480)
        Self.clearDefaults()
    }

    /// A width dragged wide while the editor was showing falls back to the
    /// 560 list maximum once only the tree is left.
    @Test @MainActor func effectiveWidth_listOnlyCapsAt560() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files
        store.filesShowsEditor = false
        store.width = 700

        let w = store.effectiveWidth(hostWidth: 2000)
        #expect(w == 560)
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_listOnlyClampsForNarrowHost() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files
        store.filesShowsEditor = false

        // Literal rather than a copy of the branch being tested.
        let w = store.effectiveWidth(hostWidth: 420)
        #expect(abs(w - 231) < 0.001) // 420 * 0.55, below the 280 list minimum
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_fullscreenFillsAvailable() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.toggle(.changes)
        store.toggleFullscreen()

        let w = store.effectiveWidth(hostWidth: 1000)
        #expect(w == CGFloat(1000))
        Self.clearDefaults()
    }

    @Test @MainActor func interactiveResizeFreezesTerminalResizeUntilEnded() {
        Self.clearDefaults()
        let store = InspectorStore()

        #expect(!store.shouldFreezeTerminalResize)
        store.beginInteractiveResize()
        #expect(store.shouldFreezeTerminalResize)
        store.endInteractiveResize()
        #expect(!store.shouldFreezeTerminalResize)
        Self.clearDefaults()
    }

    @Test @MainActor func collapseInterruptsInteractiveResize() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.expand(tab: .changes)
        store.beginInteractiveResize()

        store.toggle(.changes)

        #expect(!store.isInteractingWithWidthResize)
        Self.clearDefaults()
    }

    @Test @MainActor func enteringFullscreenInterruptsInteractiveResize() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.expand(tab: .changes)
        store.beginInteractiveResize()

        store.toggleFullscreen()

        #expect(store.isFullscreen)
        #expect(!store.isInteractingWithWidthResize)
        Self.clearDefaults()
    }
}
