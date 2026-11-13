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

    @Test func focusedPaneThatIsOurOwnMeansPanel() {
        let sessions: [[String: Any]] = [
            ["id": "A", "active": false],
            ["id": "B6F0", "active": true]
        ]
        #expect(SessionQuery.activePaneID(in: sessions, excluding: "b6f0") == nil)
        #expect(SessionQuery.activePaneID(in: sessions, excluding: "A") == "B6F0")
    }
}
