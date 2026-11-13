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

    /// npm / bun installed agents (Codex) run as `node <script>`; the agent is
    /// found from argv[1].
    @Test func readsScriptArgumentOfARunningProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["5"]
        try process.run()
        defer { process.terminate() }

        #expect(GhosttyAppManager.scriptArgument(pid: process.processIdentifier) == "5")
    }

    @Test func parsesScriptArgumentFromProcArgs() {
        var argc = Int32(3)
        var data = withUnsafeBytes(of: &argc) { Array($0) }
        data += Array("/opt/homebrew/bin/node".utf8) + [0, 0, 0]
        data += Array("node".utf8) + [0]
        data += Array("/Users/me/.bun/bin/codex".utf8) + [0]
        data += Array("resume".utf8) + [0]
        #expect(GhosttyAppManager.scriptArgument(fromProcArgs: data) == "/Users/me/.bun/bin/codex")

        argc = 1
        var bare = withUnsafeBytes(of: &argc) { Array($0) }
        bare += Array("/opt/homebrew/bin/node".utf8) + [0, 0] + Array("node".utf8) + [0]
        #expect(GhosttyAppManager.scriptArgument(fromProcArgs: bare) == nil)
    }

    @Test func unknownPIDReturnsNil() {
        // PIDs are bounded well below this, so the lookup fails.
        #expect(GhosttyAppManager.displayName(forForegroundPID: pid_t(Int32.max)) == nil)
    }
}
