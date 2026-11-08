import Testing
import Foundation
@testable import openOwl

@Suite("InspectorStore")
struct InspectorStoreTests {
    private static let keyExpanded = "openowl.rightDock.isExpanded"
    private static let keyActiveTab = "openowl.rightDock.activeTab"
    private static let keyWidth = "openowl.rightDock.width"

    private static func clearDefaults() {
        UserDefaults.standard.removeObject(forKey: keyExpanded)
        UserDefaults.standard.removeObject(forKey: keyActiveTab)
        UserDefaults.standard.removeObject(forKey: keyWidth)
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

    // MARK: - setWidth(_:hostWidth:)

    @Test @MainActor func setWidth_clampsToMinimum() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.setWidth(100, hostWidth: 2000)
        #expect(store.width == 280)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_stopsAt560() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.setWidth(2000, hostWidth: 2000)
        #expect(store.width == 560)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_normalRange() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.setWidth(400, hostWidth: 2000)
        #expect(store.width == 400)
        Self.clearDefaults()
    }

    @Test @MainActor func setWidth_handlesMaxBelowMin() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.setWidth(500, hostWidth: 100)
        #expect(store.width == 280)
        Self.clearDefaults()
    }

    // MARK: - effectiveWidth

    @Test @MainActor func effectiveWidth_clampsPersistedWidthToCurrentHost() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.width = 500

        // Literal, not maxWidth(hostWidth:) — deriving the expectation from
        // the code under test would pass for any maxWidthFraction.
        let w = store.effectiveWidth(hostWidth: 800)
        #expect(abs(w - 440) < 0.001) // 800 * 0.55
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_listOnlyReturnsStoreWidth() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files
        store.width = 480

        let w = store.effectiveWidth(hostWidth: 1200)
        #expect(w == 480)
        Self.clearDefaults()
    }

    /// A width persisted by the old dock (which could grow past 560) falls
    /// back to the 560 maximum.
    @Test @MainActor func effectiveWidth_listOnlyCapsAt560() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files
        store.width = 700

        let w = store.effectiveWidth(hostWidth: 2000)
        #expect(w == 560)
        Self.clearDefaults()
    }

    @Test @MainActor func effectiveWidth_listOnlyClampsForNarrowHost() {
        Self.clearDefaults()
        let store = InspectorStore()
        store.activeTab = .files

        // Literal rather than a copy of the branch being tested.
        let w = store.effectiveWidth(hostWidth: 420)
        #expect(abs(w - 231) < 0.001) // 420 * 0.55, below the 280 list minimum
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
}
