import Foundation

/// Non-interactive access to the session list, used by `ls`, `attach`, `send`
/// and by the panel when it needs just the data.
enum SessionQuery {
    static func list() -> [[String: Any]] {
        guard let client = try? ControlClient(),
              let reply = client.request(["op": "list"]),
              let sessions = reply["sessions"] as? [[String: Any]] else {
            return []
        }
        return sessions
    }

    /// The pane focused on the desktop right now (`"active"` in the list), which
    /// a bare `openowl` attaches straight away. nil means: show the panel.
    static func activePaneID(in sessions: [[String: Any]]) -> String? {
        sessions.first { $0["active"] as? Bool == true }?["id"] as? String
    }

    static func printTable(_ sessions: [[String: Any]]) {
        guard !sessions.isEmpty else {
            print("no sessions — open a project in openOwl first")
            return
        }
        var lastProject = ""
        for session in sessions {
            let project = session["project"] as? String ?? "Sessions"
            if project != lastProject {
                lastProject = project
                print(project)
            }
            let dot = (session["status"] as? String) == "running" ? "●" : "○"
            let name = session["foreground"] as? String ?? "shell"
            let cwd = session["cwd"] as? String ?? ""
            print("  \(dot) \(name.padding(toLength: 12, withPad: " ", startingAt: 0)) \(cwd)")
        }
    }
}
