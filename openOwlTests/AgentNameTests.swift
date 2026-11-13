import Testing
@testable import openOwl

/// Agent detection from the foreground executable path. Agents hide behind
/// runtime names (`node`) or version directories (`2.1.312`), which is what the
/// remote panel and the status bar would otherwise display.
@Suite("AgentName")
struct AgentNameTests {

    @Test func detectsClaudeFromVersionDirectory() {
        #expect(GhosttyAppManager.agentName(
            forExecutablePath: "/Users/me/.local/share/claude/versions/2.1.312"
        ) == "claude")
    }

    @Test func detectsClaudeFromInstallDirectory() {
        #expect(GhosttyAppManager.agentName(
            forExecutablePath: "/Users/me/.claude/local/node_modules/.bin/claude"
        ) == "claude")
    }

    @Test func detectsCodex() {
        #expect(GhosttyAppManager.agentName(forExecutablePath: "/Users/me/.codex/bin/codex") == "codex")
    }

    /// `~/.bun/bin/codex` resolves to the npm package's launcher script.
    @Test func detectsCodexLauncherScript() {
        #expect(GhosttyAppManager.agentName(
            forExecutablePath: "/Users/me/node_modules/@openai/codex/bin/codex.js"
        ) == "codex")
    }

    @Test func detectsPi() {
        #expect(GhosttyAppManager.agentName(forExecutablePath: "/Users/me/.pi/agent/bin/pi") == "pi")
    }

    @Test func ignoresOrdinaryBinaries() {
        for path in ["/bin/zsh", "/opt/homebrew/bin/git", "/usr/bin/ssh", "/opt/homebrew/bin/node"] {
            #expect(GhosttyAppManager.agentName(forExecutablePath: path) == nil, "\(path)")
        }
    }
}
