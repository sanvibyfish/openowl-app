import Testing
import Foundation
@testable import openOwl

/// Covers the pid → display-name half of the status bar's foreground process chip.
/// The libghostty call (`ghostty_surface_foreground_pid`) needs a live surface, so
/// it is exercised by running the app.
@Suite("GhosttyForegroundProcess")
struct GhosttyForegroundProcessTests {

    @Test func resolvesRunningProcessName() {
        // The test host is the openOwl app itself.
        #expect(GhosttyAppManager.displayName(forForegroundPID: getpid()) == "openOwl")
    }

    @Test func hidesIdleShells() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", "sleep 2"]
        try process.run()
        defer { process.terminate() }

        // A shell in the foreground means nothing interesting is running.
        #expect(GhosttyAppManager.displayName(forForegroundPID: process.processIdentifier) == nil)
    }

    @Test func showsNonShellProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["2"]
        try process.run()
        defer { process.terminate() }

        #expect(GhosttyAppManager.displayName(forForegroundPID: process.processIdentifier) == "sleep")
    }

    @Test func unknownPIDReturnsNil() {
        // PIDs are bounded well below this, so the lookup fails.
        #expect(GhosttyAppManager.displayName(forForegroundPID: pid_t(Int32.max)) == nil)
    }
}
