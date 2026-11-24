import Foundation
import Observation

/// A terminal signal that says something about a coding agent (REQ-005 §3).
/// Titles come from GHOSTTY_ACTION_SET_TITLE, the rest from their own actions.
enum AgentSignal: Equatable {
    case title(String)
    /// OSC 9;4: `true` for INDETERMINATE, `false` for REMOVE. The other
    /// states were never observed from an agent and are not mapped.
    case progress(active: Bool)
    case notification(title: String, body: String)
    /// The foreground command exited: OSC 133;D from shell integration, or
    /// SHOW_CHILD_EXITED when the pane's own process exits.
    case commandFinished
}

enum AgentKind: String {
    case claude
    case codex

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }
}

enum AgentState: String {
    case working
    case needsYou
    case done
    case idle
}

struct AgentPaneStatus: Equatable {
    var agent: AgentKind
    var state: AgentState
    /// One line from the title: Claude's session topic, Codex's task.
    var task: String?
    /// When `state` began.
    var since: Date
    /// Claude: an OSC 9;4 turn is open (set by INDETERMINATE, cleared by REMOVE).
    var progressActive = false
    /// Claude: the title went idle (`✳`) while the turn is still open. A
    /// permission prompt looks like this; so does the 4ms before a normal
    /// REMOVE, which is why it only counts after `AgentStatusMachine.needsYouDelay`.
    var quietSince: Date?
    /// Codex: this entry opened on a spinner, which is Codex loading after
    /// launch; when it stops the agent is ready, not done.
    var isStarting = false
}

/// What a pane title says, by the formats measured in REQ-005 §3.
enum AgentTitle: Equatable {
    /// `✳ topic` (idle) or `◐ topic` / `◑ topic` (working).
    case claude(working: Bool, topic: String?)
    /// Braille spinner prefix: `⠦ task | dir` or `⠦ dir`.
    case codexWorking(task: String?)
    /// `[ ! ] Action Required | task | dir` (blinks with `[ . ]`).
    case codexNeedsYou(task: String?)
    /// Anything else. For Codex that is idle: `task | dir` or `dir`.
    case plain(task: String?)

    static func parse(_ title: String) -> AgentTitle {
        if let rest = title.dropPrefix("✳ ") {
            return .claude(working: false, topic: claudeTopic(rest))
        }
        if let rest = title.dropPrefix("◐ ") ?? title.dropPrefix("◑ ") {
            return .claude(working: true, topic: claudeTopic(rest))
        }
        if let rest = title.dropPrefix("[ ! ] Action Required") ?? title.dropPrefix("[ . ] Action Required") {
            return .codexNeedsYou(task: codexTask(rest.dropPrefix(" | ") ?? rest))
        }
        if let first = title.unicodeScalars.first, (0x2800...0x28FF).contains(first.value),
           let rest = String(title.unicodeScalars.dropFirst()).dropPrefix(" ") {
            return .codexWorking(task: codexTask(rest))
        }
        return .plain(task: codexTask(title))
    }

    /// "Claude Code" is the placeholder before the session has a topic.
    private static func claudeTopic(_ text: String) -> String? {
        text.isEmpty || text == "Claude Code" ? nil : text
    }

    /// `task | dir` → task; a bare `dir` has no task.
    private static func codexTask(_ text: String) -> String? {
        guard let range = text.range(of: " | ", options: .backwards) else { return nil }
        let task = String(text[..<range.lowerBound])
        return task.isEmpty ? nil : task
    }
}

private extension String {
    func dropPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}

/// Pure per-pane transitions (REQ-005 §4). The store feeds it signals and
/// calls `settle` once `needsYouDelay` has passed after a quiet title.
enum AgentStatusMachine {
    /// Claude's idle glyph arrives 1–4ms before REMOVE at the end of a turn;
    /// at a permission prompt REMOVE never comes.
    static let needsYouDelay: TimeInterval = 1

    /// - Parameters:
    ///   - foregroundAgent: the agent `GhosttyAppManager.foregroundProcessName`
    ///     sees in the pane. Only asked for titles Codex could have set.
    ///   - inView: the user is looking at this pane; a finished turn goes
    ///     straight to idle instead of done.
    static func apply(
        _ signal: AgentSignal,
        to status: AgentPaneStatus?,
        at now: Date,
        foregroundAgent: () -> String?,
        inView: Bool
    ) -> AgentPaneStatus? {
        switch signal {
        case .commandFinished:
            return nil

        case .progress(let active):
            guard var status, status.agent == .claude else { return status }
            status.progressActive = active
            status.quietSince = nil
            if active {
                status.enter(.working, at: now)
            } else {
                status.finish(at: now, inView: inView)
            }
            return status

        case .notification:
            // Claude's permission prompt. Only while the turn is open: a
            // notification after a finished turn is not a question.
            guard var status, status.progressActive else { return status }
            status.quietSince = nil
            status.enter(.needsYou, at: now)
            return status

        case .title(let title):
            return applyTitle(AgentTitle.parse(title), to: status, at: now, foregroundAgent: foregroundAgent, inView: inView)
        }
    }

    /// A quiet Claude title that outlasted `needsYouDelay` is a prompt.
    static func settle(_ status: AgentPaneStatus, at now: Date) -> AgentPaneStatus {
        guard let quietSince = status.quietSince, now.timeIntervalSince(quietSince) >= needsYouDelay else {
            return status
        }
        var status = status
        status.quietSince = nil
        status.enter(.needsYou, at: quietSince)
        return status
    }

    private static func applyTitle(
        _ title: AgentTitle,
        to existing: AgentPaneStatus?,
        at now: Date,
        foregroundAgent: () -> String?,
        inView: Bool
    ) -> AgentPaneStatus? {
        switch title {
        case .claude(let working, let topic):
            var status = existing.filter(.claude)
                ?? AgentPaneStatus(agent: .claude, state: working ? .working : .idle, since: now)
            if let topic { status.task = topic }
            if working {
                status.quietSince = nil
                status.enter(.working, at: now)
            } else if status.progressActive {
                if status.quietSince == nil { status.quietSince = now }
            } else {
                status.finish(at: now, inView: inView)
            }
            return status

        case .codexWorking(let task), .codexNeedsYou(let task):
            guard existing.filter(.codex) != nil || foregroundAgent() == AgentKind.codex.rawValue else {
                return existing
            }
            let state: AgentState = if case .codexWorking = title { .working } else { .needsYou }
            var status = existing.filter(.codex)
                ?? AgentPaneStatus(agent: .codex, state: state, since: now, isStarting: state == .working)
            if let task { status.task = task }
            status.enter(state, at: now)
            return status

        case .plain(let task):
            // A shell title, or Codex at rest. Claude never sets a bare title,
            // so its pane leaving the formats means it exited.
            guard foregroundAgent() == AgentKind.codex.rawValue else { return nil }
            var status = existing.filter(.codex) ?? AgentPaneStatus(agent: .codex, state: .idle, since: now)
            if let task { status.task = task }
            status.finish(at: now, inView: inView || status.isStarting)
            status.isStarting = false
            return status
        }
    }
}

private extension Optional<AgentPaneStatus> {
    /// The status if it belongs to `agent`; another agent's status is replaced.
    func filter(_ agent: AgentKind) -> AgentPaneStatus? {
        flatMap { $0.agent == agent ? $0 : nil }
    }
}

private extension AgentPaneStatus {
    mutating func enter(_ newState: AgentState, at date: Date) {
        guard state != newState else { return }
        state = newState
        since = date
    }

    /// The end of a turn: done unless the user watched it happen.
    mutating func finish(at date: Date, inView: Bool) {
        guard state == .working || state == .needsYou else { return }
        enter(inView ? .idle : .done, at: date)
    }
}

/// Agent status per pane, fed by `GhosttyAppManager` (REQ-005). Read by the
/// sidebar Agents section, the status bar, tab chips, ⌘⇧J and the control
/// protocol's `list`.
@MainActor
@Observable
final class AgentStatusStore {
    private(set) var panes: [UUID: AgentPaneStatus] = [:]

    /// The pane the user is looking at: focused, terminal in front, app
    /// active. A finished turn there goes to idle, and done clears on arrival.
    var viewedPaneID: UUID? {
        didSet {
            guard let viewedPaneID, panes[viewedPaneID]?.state == .done else { return }
            panes[viewedPaneID]?.state = .idle
            panes[viewedPaneID]?.since = Date()
        }
    }

    func apply(_ signal: AgentSignal, to paneID: UUID, at now: Date = Date(), foregroundAgent: () -> String?) {
        let status = AgentStatusMachine.apply(
            signal,
            to: panes[paneID],
            at: now,
            foregroundAgent: foregroundAgent,
            inView: viewedPaneID == paneID
        )
        if panes[paneID] != status { panes[paneID] = status }
        guard let quietSince = status?.quietSince, quietSince == now else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + AgentStatusMachine.needsYouDelay) { [weak self] in
            guard let self, let current = self.panes[paneID] else { return }
            let settled = AgentStatusMachine.settle(current, at: Date())
            if settled != current { self.panes[paneID] = settled }
        }
    }

    func remove(_ paneID: UUID) {
        panes[paneID] = nil
    }

    func count(_ state: AgentState) -> Int {
        panes.values.filter { $0.state == state }.count
    }

    /// ⌘⇧J target: the pane that has waited longest.
    var oldestNeedsYouPaneID: UUID? {
        panes.filter { $0.value.state == .needsYou }.min { $0.value.since < $1.value.since }?.key
    }
}
