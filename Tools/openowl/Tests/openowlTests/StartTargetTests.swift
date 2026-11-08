import Testing
@testable import openowl

@Suite("Bare openowl start target")
struct StartTargetTests {

    @Test func picksThePaneFocusedOnTheDesktop() {
        let sessions: [[String: Any]] = [
            ["id": "A", "active": false],
            ["id": "B", "active": true],
            ["id": "C"]
        ]
        #expect(SessionQuery.activePaneID(in: sessions) == "B")
    }

    @Test func noActivePaneMeansPanel() {
        let sessions: [[String: Any]] = [
            ["id": "A", "active": false],
            ["id": "B"]
        ]
        #expect(SessionQuery.activePaneID(in: sessions) == nil)
    }

    @Test func noSessionsMeansPanel() {
        #expect(SessionQuery.activePaneID(in: []) == nil)
    }
}
