import Testing
@testable import openowl

@Suite("Console rendering")
struct RenderTests {

    @Test func padPadsToWidth() {
        #expect(Render.pad("abc", 6) == "abc   ")
    }

    @Test func padTruncatesLongValues() {
        let padded = Render.pad(String(repeating: "x", count: 30), 10)
        #expect(Render.plain(padded).count == 10)
        #expect(padded.hasSuffix("…"))
    }

    @Test func padIgnoresColorSequencesWhenMeasuring() {
        let colored = Console.color(32, "run")
        #expect(Render.plain(Render.pad(colored, 8)).count == 8)
    }

    @Test func shortIDFallsBackToSessionUUIDPrefix() {
        let session: [String: Any] = ["id": "5F2236AE-85A1-4754-9AC4-B0D25CEECD6A"]
        #expect(Render.shortID(session) == "5F2236AE")
    }
}
