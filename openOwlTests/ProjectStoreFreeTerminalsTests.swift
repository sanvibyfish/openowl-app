import Testing
import Foundation
@testable import openOwl

@Suite("ProjectStore Free Terminal (Home)")
struct ProjectStoreFreeTerminalsTests {

    // MARK: - activate / activeKind

    @Test @MainActor func activate_freeTerminal_clearsActiveProjectID() {
        let store = makeIsolatedProjectStore()
        let termID = store.freeTerminalID
        store.activeProjectID = "fake-project-id"

        #expect(store.activate(.freeTerminal(termID)))

        // activate is async — drive the runloop briefly
        let exp = Date().addingTimeInterval(1.0)
        while Date() < exp && (store.activeProjectID != nil || store.activeFreeTerminalID == nil) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }

        #expect(store.activeProjectID == nil)
        #expect(store.activeFreeTerminalID == termID)
    }

    @Test @MainActor func activate_unknownFreeTerminal_isNoOp() {
        let store = makeIsolatedProjectStore()
        let originalActive = store.activeFreeTerminalID

        #expect(!store.activate(.freeTerminal(UUID())))

        // Wait briefly to ensure no async update sneaks in
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        #expect(store.activeFreeTerminalID == originalActive)
    }

    @Test @MainActor func activate_currentFreeTerminal_reportsSuccessWithoutChangingSelection() {
        let store = makeIsolatedProjectStore()
        let terminalID = store.freeTerminalID
        #expect(store.activate(.freeTerminal(terminalID)))

        #expect(store.activate(.freeTerminal(terminalID)))
        #expect(store.activeFreeTerminalID == terminalID)
    }

    @Test @MainActor func activate_freeTerminal_reportsVetoAndKeepsProjectSelection() {
        let store = makeIsolatedProjectStore()
        let projectURL = URL(
            fileURLWithPath: "/tmp/test-terminal-veto-project-\(UUID().uuidString)",
            isDirectory: true
        )
        store.addOrActivateProject(projectURL)
        let projectID = store.activeProjectID
        let terminalID = store.freeTerminalID
        let approverID = UUID()
        store.registerActiveContextChangeApprover(id: approverID) { false }

        #expect(!store.activate(.freeTerminal(terminalID)))
        #expect(store.activeProjectID == projectID)
        #expect(store.activeFreeTerminalID == nil)
    }

    @Test @MainActor func activeKind_reflectsProjectFirst() {
        let store = makeIsolatedProjectStore()
        store.activeProjectID = "proj-1"

        if case .project(let id) = store.activeKind {
            #expect(id == "proj-1")
        } else {
            Issue.record("Expected .project case")
        }
    }

    @Test @MainActor func activeKind_reflectsFreeTerminalWhenNoProject() {
        let store = makeIsolatedProjectStore()
        let termID = store.freeTerminalID
        store.activeProjectID = nil
        store.activeFreeTerminalID = termID

        if case .freeTerminal(let id) = store.activeKind {
            #expect(id == termID)
        } else {
            Issue.record("Expected .freeTerminal case")
        }
    }

    @Test @MainActor func setActiveProjectID_clearsActiveFreeTerminal() {
        let store = makeIsolatedProjectStore()
        let termID = store.freeTerminalID
        store.activeFreeTerminalID = termID
        #expect(store.activeFreeTerminalID == termID)

        store.activeProjectID = "some-project"

        #expect(store.activeFreeTerminalID == nil)
    }
}
