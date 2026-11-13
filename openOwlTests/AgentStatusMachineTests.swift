import Foundation
import Testing
@testable import openOwl

/// Agent status from terminal signals (REQ-005). The fixtures are the
/// `agent-signal` log lines recorded in Phase 1 (REQ-005 §3), verbatim
/// except for the date and pane id prefix; long runs of identical spinner
/// frames are trimmed.
@Suite("AgentStatusMachine")
struct AgentStatusMachineTests {

    // MARK: - Fixtures (2026-11-13, Claude Code 2.1.323, Codex 0.164.0)

    /// "reply with the word ok", then "run ls with your bash tool" (allowed
    /// without asking), then "run: touch probe.txt (bash tool)" left at the
    /// permission prompt.
    static let claudeAskOkThenPrompt = """
    11:09:36.415 SET_TITLE "sanvi@Sanvi-MacBook: /private/tmp/claude-501/-Users-sanvi-Documents-workspace-ios-openowl-app/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    11:09:37.108 SET_TITLE "env | grep -c CLAUDE; claude --permission-mode default"
    11:09:37.592 SET_TITLE "✳ Claude Code"
    11:09:37.599 PROGRESS_REPORT state=0 progress=-1
    11:09:51.996 SET_TITLE "◐ Claude Code"
    11:09:52.005 PROGRESS_REPORT state=3 progress=-1
    11:09:52.891 SET_TITLE "◐ Reply with ok"
    11:09:52.957 SET_TITLE "◑ Reply with ok"
    11:09:53.918 SET_TITLE "◐ Reply with ok"
    11:09:54.030 SET_TITLE "✳ Reply with ok"
    11:09:54.034 PROGRESS_REPORT state=0 progress=-1
    11:10:24.909 SET_TITLE "◐ Reply with ok"
    11:10:24.912 PROGRESS_REPORT state=3 progress=-1
    11:10:25.870 SET_TITLE "◑ Reply with ok"
    11:10:29.714 SET_TITLE "◑ Reply with ok"
    11:10:30.443 SET_TITLE "✳ Reply with ok"
    11:10:30.443 PROGRESS_REPORT state=0 progress=-1
    11:10:51.678 SET_TITLE "◑ Reply with ok"
    11:10:51.683 PROGRESS_REPORT state=3 progress=-1
    11:10:52.642 SET_TITLE "◐ Reply with ok"
    11:10:53.305 SET_TITLE "✳ Reply with ok"
    11:10:59.307 DESKTOP_NOTIFICATION title="Claude Code" body="Claude needs your permission"
    """

    /// Fresh session: "run: touch probe.txt (bash tool)", prompt, approved
    /// with Enter, done.
    static let claudePermissionApproved = """
    11:12:08.633 SET_TITLE "claude --permission-mode default"
    11:12:09.520 SET_TITLE "✳ Claude Code"
    11:12:09.524 PROGRESS_REPORT state=0 progress=-1
    11:12:15.792 SET_TITLE "◐ Claude Code"
    11:12:15.792 PROGRESS_REPORT state=3 progress=-1
    11:12:16.608 SET_TITLE "◐ Touch probe.txt"
    11:12:16.669 SET_TITLE "◑ Touch probe.txt"
    11:12:17.615 SET_TITLE "◐ Touch probe.txt"
    11:12:17.672 SET_TITLE "✳ Touch probe.txt"
    11:12:23.677 DESKTOP_NOTIFICATION title="Claude Code" body="Claude needs your permission"
    11:12:36.627 SET_TITLE "◐ Touch probe.txt"
    11:12:37.638 SET_TITLE "◑ Touch probe.txt"
    11:12:38.550 SET_TITLE "◐ Touch probe.txt"
    11:12:39.514 SET_TITLE "◑ Touch probe.txt"
    11:12:39.602 SET_TITLE "✳ Touch probe.txt"
    11:12:39.602 PROGRESS_REPORT state=0 progress=-1
    """

    /// "write a 300 word story", then `/exit` while it works.
    static let claudeExit = """
    11:15:57.334 SET_TITLE "claude --permission-mode default"
    11:15:57.925 SET_TITLE "✳ Claude Code"
    11:15:57.929 PROGRESS_REPORT state=0 progress=-1
    11:16:04.353 SET_TITLE "◐ Claude Code"
    11:16:04.360 PROGRESS_REPORT state=3 progress=-1
    11:16:05.315 SET_TITLE "◑ Claude Code"
    11:16:05.356 SET_TITLE "◑ Short story writing request"
    11:16:12.047 SET_TITLE "◐ Short story writing request"
    11:16:12.490 PROGRESS_REPORT state=0 progress=-1
    11:16:12.490 SET_TITLE "/private/tmp/claude-501/-Users-sanvi-Documents-workspace-ios-openowl-app/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    11:16:13.006 SET_TITLE "◑ Short story writing request"
    11:16:13.129 SET_TITLE "sanvi@Sanvi-MacBook: /private/tmp/claude-501/-Users-sanvi-Documents-workspace-ios-openowl-app/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    11:16:13.130 COMMAND_FINISHED exit=0 durationNs=15795385791
    11:16:13.130 SET_TITLE "…/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    """

    /// A new prompt sent while the previous turn is still working.
    static let claudeNewPromptWhileWorking = """
    11:16:37.664 SET_TITLE "◐ Claude Code"
    11:16:37.664 PROGRESS_REPORT state=3 progress=-1
    11:16:38.524 SET_TITLE "◐ 200 word poem"
    11:16:56.879 SET_TITLE "◐ 200 word poem"
    11:16:57.770 SET_TITLE "✳ 200 word poem"
    11:16:57.771 PROGRESS_REPORT state=0 progress=-1
    11:16:57.771 SET_TITLE "◐ 200 word poem"
    11:16:57.772 PROGRESS_REPORT state=3 progress=-1
    11:16:58.727 SET_TITLE "◑ 200 word poem"
    """

    /// `codex -a on-request -s read-only`: trust prompt, "reply with the word
    /// ok", then "run the shell command: touch probe2.txt", approval, done,
    /// `/quit`.
    static let codexSession = """
    11:17:48.575 SET_TITLE "codex -a on-request -s read-only"
    11:18:08.761 SET_TITLE "agent-probe"
    11:18:12.943 SET_TITLE "⠦ agent-probe"
    11:18:14.240 SET_TITLE "⠼ agent-probe"
    11:18:16.903 SET_TITLE "agent-probe"
    11:19:05.167 SET_TITLE "⠼ agent-probe"
    11:19:10.616 SET_TITLE "[ . ] Action Required | agent-probe"
    11:19:11.624 SET_TITLE "[ ! ] Action Required | agent-probe"
    11:19:13.030 SET_TITLE "[ ! ] Action Required | Run touch probe2.txt | agent-probe"
    11:19:13.970 SET_TITLE "[ . ] Action Required | Run touch probe2.txt | agent-probe"
    11:19:54.289 SET_TITLE "[ . ] Action Required | Run touch probe2.txt | agent-probe"
    11:19:54.619 SET_TITLE "⠇ Run touch probe2.txt | agent-probe"
    11:19:58.727 SET_TITLE "Run touch probe2.txt | agent-probe"
    11:20:17.671 SET_TITLE "/private/tmp/claude-501/-Users-sanvi-Documents-workspace-ios-openowl-app/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    11:20:17.857 SET_TITLE "sanvi@Sanvi-MacBook: /private/tmp/claude-501/-Users-sanvi-Documents-workspace-ios-openowl-app/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    11:20:17.871 COMMAND_FINISHED exit=0 durationNs=149193512375
    11:20:17.871 SET_TITLE "…/e3dccfcb-dff6-4e0a-bd2e-4d3a8a3931ff/scratchpad/agent-probe"
    """

    /// Codex relaunched in a folder it already trusts: a loading spinner,
    /// then the ready title. Recorded after `/quit` in Phase 2.
    static let codexLaunch = """
    11:36:37.657 SET_TITLE "⠼ agent-probe"
    11:36:37.774 SET_TITLE "⠴ agent-probe"
    11:36:39.183 SET_TITLE "⠏ agent-probe"
    11:36:39.286 SET_TITLE "⠋ agent-probe"
    11:36:39.301 SET_TITLE "agent-probe"
    """

    // MARK: - Replay

    struct Step {
        let time: Date
        let signal: AgentSignal
        let line: String
    }

    static func time(_ clock: String) -> Date {
        let parts = clock.split(separator: ":").map { Double($0)! }
        return Date(timeIntervalSinceReferenceDate: parts[0] * 3600 + parts[1] * 60 + parts[2])
    }

    static func steps(_ fixture: String) -> [Step] {
        fixture.split(separator: "\n").map { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            let fields = line.split(separator: " ", maxSplits: 2).map(String.init)
            let rest = fields.count > 2 ? fields[2] : ""
            let signal: AgentSignal
            switch fields[1] {
            case "SET_TITLE":
                signal = .title(String(rest.dropFirst().dropLast()))
            case "PROGRESS_REPORT":
                signal = .progress(active: rest.hasPrefix("state=3"))
            case "DESKTOP_NOTIFICATION":
                let quoted = rest.split(separator: "\"").map(String.init)
                signal = .notification(title: quoted[1], body: quoted[3])
            case "COMMAND_FINISHED":
                signal = .commandFinished
            default:
                fatalError("unknown fixture line \(line)")
            }
            return Step(time: time(fields[0]), signal: signal, line: line)
        }
    }

    /// Feeds the fixture through the machine the way the store does,
    /// including the delayed `settle`. Returns the status after each line.
    static func replay(
        _ fixture: String,
        foreground: (Date) -> String? = { _ in nil },
        inView: Bool = false,
        until end: Date? = nil
    ) -> [(line: String, status: AgentPaneStatus?)] {
        var status: AgentPaneStatus?
        var trace: [(line: String, status: AgentPaneStatus?)] = []
        func settleIfDue(before time: Date) {
            guard let current = status, let quiet = current.quietSince else { return }
            let due = quiet.addingTimeInterval(AgentStatusMachine.needsYouDelay)
            if due <= time { status = AgentStatusMachine.settle(current, at: due) }
        }
        for step in steps(fixture) {
            settleIfDue(before: step.time)
            status = AgentStatusMachine.apply(
                step.signal,
                to: status,
                at: step.time,
                foregroundAgent: { foreground(step.time) },
                inView: inView
            )
            trace.append((step.line, status))
        }
        if let end { settleIfDue(before: end) }
        trace.append(("end", status))
        return trace
    }

    /// Consecutive distinct states, nil for "no agent".
    static func states(_ trace: [(line: String, status: AgentPaneStatus?)]) -> [AgentState?] {
        var result: [AgentState?] = []
        for entry in trace where result.last.map({ $0 != entry.status?.state }) ?? true {
            result.append(entry.status?.state)
        }
        return result
    }

    // MARK: - Claude Code

    @Test func claude_answerThenPermissionPrompt() {
        let trace = Self.replay(Self.claudeAskOkThenPrompt, until: Self.time("11:11:00.000"))
        #expect(Self.states(trace) == [nil, .idle, .working, .done, .working, .done, .working, .needsYou])

        let final = trace.last!.status!
        #expect(final.agent == .claude)
        #expect(final.task == "Reply with ok")
        // Needs you from the quiet title, 6s before the notification confirms it.
        #expect(final.since == Self.time("11:10:53.305"))
    }

    @Test func claude_placeholderTopicIsNoTask() {
        let trace = Self.replay(Self.claudeAskOkThenPrompt)
        let ready = trace.first { $0.line.contains("\"✳ Claude Code\"") }!.status!
        #expect(ready.state == .idle)
        #expect(ready.task == nil)
    }

    @Test func claude_permissionApprovedThenDone() {
        let trace = Self.replay(Self.claudePermissionApproved)
        #expect(Self.states(trace) == [nil, .idle, .working, .needsYou, .working, .done])

        let prompt = trace.first { $0.line.hasPrefix("11:12:23.677") }!.status!
        #expect(prompt.state == .needsYou)
        #expect(prompt.since == Self.time("11:12:17.672"))

        let done = trace.last!.status!
        #expect(done.task == "Touch probe.txt")
        #expect(done.since == Self.time("11:12:39.602"))
        #expect(!done.progressActive)
    }

    /// Without the 1s wait the 4ms gap between "✳" and REMOVE would flash
    /// needs-you at the end of every turn.
    @Test func claude_endOfTurnNeverFlashesNeedsYou() {
        for fixture in [Self.claudeAskOkThenPrompt, Self.claudePermissionApproved, Self.claudeNewPromptWhileWorking] {
            let trace = Self.replay(fixture)
            let turnEnds = trace.indices.filter { trace[$0].line.contains("state=0") }
            for index in turnEnds where index > 0 {
                #expect(trace[index - 1].status?.state != .needsYou, "\(trace[index - 1].line)")
            }
        }
    }

    @Test func claude_newPromptWhileWorking() {
        let trace = Self.replay(Self.claudeNewPromptWhileWorking)
        #expect(Self.states(trace) == [.working, .done, .working])
        #expect(trace.last!.status!.task == "200 word poem")
    }

    @Test func claude_exitRemovesTheAgent() {
        let trace = Self.replay(Self.claudeExit, foreground: { _ in "claude" })
        // The REMOVE at /exit ends the turn; the shell title then drops the
        // agent, and a late spinner frame is dropped again by the next one.
        #expect(Self.states(trace) == [nil, .idle, .working, .done, nil, .working, nil])
        #expect(trace.last!.status == nil)
    }

    @Test func claude_turnEndingInViewIsIdle() {
        let trace = Self.replay(Self.claudePermissionApproved, inView: true)
        #expect(Self.states(trace) == [nil, .idle, .working, .needsYou, .working, .idle])
    }

    // MARK: - Codex

    /// Codex only retitles; the pane is Codex while its foreground process is.
    @Test func codex_session() {
        let exit = Self.time("11:20:17.700")
        let trace = Self.replay(Self.codexSession, foreground: { $0 < exit ? "codex" : nil })
        #expect(Self.states(trace) == [.idle, .working, .done, .working, .needsYou, .working, .done, nil])

        let prompt = trace.first { $0.line.hasPrefix("11:19:13.030") }!.status!
        #expect(prompt.state == .needsYou)
        #expect(prompt.task == "Run touch probe2.txt")
        #expect(prompt.since == Self.time("11:19:10.616"))

        let done = trace.first { $0.line.hasPrefix("11:19:58.727") }!.status!
        #expect(done.state == .done)
        #expect(done.task == "Run touch probe2.txt")
    }

    @Test func codex_launchSpinnerEndsIdle() {
        let trace = Self.replay(Self.codexLaunch, foreground: { _ in "codex" })
        #expect(Self.states(trace) == [.working, .idle])
        #expect(trace.last!.status!.isStarting == false)
    }

    @Test func codex_titlesWithoutCodexInForegroundAreIgnored() {
        let trace = Self.replay(Self.codexSession, foreground: { _ in "node" })
        #expect(trace.allSatisfy { $0.status == nil })
    }

    // MARK: - Not agents

    @Test func shellPanesNeverGetAStatus() {
        var status: AgentPaneStatus?
        for signal: AgentSignal in [
            .title("sanvi@Sanvi-MacBook: ~/src"),
            .progress(active: true),
            .notification(title: "build", body: "done"),
            .title("⠋ npm install"),
            .progress(active: false),
            .commandFinished,
        ] {
            status = AgentStatusMachine.apply(signal, to: status, at: Date(), foregroundAgent: { nil }, inView: false)
            #expect(status == nil)
        }
    }

    @Test func notificationAfterTheTurnIsNotNeedsYou() {
        let trace = Self.replay(Self.claudePermissionApproved)
        let after = AgentStatusMachine.apply(
            .notification(title: "Claude Code", body: "Claude is waiting for your input"),
            to: trace.last!.status,
            at: Self.time("11:13:40.000"),
            foregroundAgent: { nil },
            inView: false
        )
        #expect(after?.state == .done)
    }

    // MARK: - Titles

    @Test func parsesTitles() {
        #expect(AgentTitle.parse("✳ Claude Code") == .claude(working: false, topic: nil))
        #expect(AgentTitle.parse("◑ Touch probe.txt") == .claude(working: true, topic: "Touch probe.txt"))
        #expect(AgentTitle.parse("⠦ agent-probe") == .codexWorking(task: nil))
        #expect(AgentTitle.parse("⠇ Run touch probe2.txt | agent-probe") == .codexWorking(task: "Run touch probe2.txt"))
        #expect(AgentTitle.parse("[ . ] Action Required | agent-probe") == .codexNeedsYou(task: nil))
        #expect(AgentTitle.parse("[ ! ] Action Required | Run touch probe2.txt | agent-probe")
            == .codexNeedsYou(task: "Run touch probe2.txt"))
        #expect(AgentTitle.parse("Run touch probe2.txt | agent-probe") == .plain(task: "Run touch probe2.txt"))
        #expect(AgentTitle.parse("sanvi@Sanvi-MacBook: ~/src") == .plain(task: nil))
    }
}

@Suite("AgentStatusStore")
@MainActor
struct AgentStatusStoreTests {

    private func store(replaying fixture: String, into paneID: UUID, store: AgentStatusStore) {
        for step in AgentStatusMachineTests.steps(fixture) {
            store.apply(step.signal, to: paneID, at: step.time, foregroundAgent: { nil })
        }
    }

    @Test func viewingADonePaneMakesItIdle() {
        let agents = AgentStatusStore()
        let pane = UUID()
        store(replaying: AgentStatusMachineTests.claudeNewPromptWhileWorking, into: pane, store: agents)
        agents.apply(.progress(active: false), to: pane, at: Date(), foregroundAgent: { nil })
        #expect(agents.panes[pane]?.state == .done)

        agents.viewedPaneID = pane
        #expect(agents.panes[pane]?.state == .idle)
    }

    @Test func oldestNeedsYouWins_andCountsFollowState() {
        let agents = AgentStatusStore()
        let first = UUID()
        let second = UUID()
        let working = UUID()
        // Two prompts, the second one later; settle as the timer would.
        for (pane, offset) in [(second, 60.0), (first, 0.0)] {
            let start = Date(timeIntervalSinceReferenceDate: 1_000 + offset)
            agents.apply(.title("◐ Claude Code"), to: pane, at: start, foregroundAgent: { nil })
            agents.apply(.progress(active: true), to: pane, at: start, foregroundAgent: { nil })
            agents.apply(
                .notification(title: "Claude Code", body: "Claude needs your permission"),
                to: pane,
                at: start.addingTimeInterval(6),
                foregroundAgent: { nil }
            )
        }
        agents.apply(.title("◐ Claude Code"), to: working, at: Date(), foregroundAgent: { nil })

        #expect(agents.oldestNeedsYouPaneID == first)
        #expect(agents.count(.needsYou) == 2)
        #expect(agents.count(.working) == 1)

        agents.remove(first)
        #expect(agents.oldestNeedsYouPaneID == second)
    }
}
