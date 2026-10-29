import Darwin
import Foundation

/// The product: a full-screen session dashboard. Open it from any shell (phone
/// over UU Remote's terminal / ssh / local Terminal) and everything happens on
/// screen — no subcommands to remember.
///
///   ┌ header ─────────────────────────────────────────────┐
///   │ openOwl · 3 sessions · 1 running           23:41    │
///   ├ sessions ───────────────────────────────────────────┤
///   │ ▸ thai-learn-web                          Tab 1     │
///   │     ● claude   running   ~/ws/thai-learn-web         │
///   │     ○ zsh      idle      ~/ws/thai-learn-web         │
///   │   api-playground                          Tab 2     │
///   │     ○ zsh      idle      ~/ws/api                    │
///   ├ preview ────────────────────────────────────────────┤
///   │ last lines of the highlighted pane, live             │
///   ├ footer ─────────────────────────────────────────────┤
///   │ j/k move   ⏎ attach   n new   r refresh   q quit     │
///   └─────────────────────────────────────────────────────┘
enum ManagerTUI {
    private static let headerRows = 2
    private static let footerRows = 2
    private static let minPreviewRows = 4

    static func run() -> Int32 {
        guard Console.isTTY else {
            // Piped: never block waiting for keys.
            printSessions(fetchSessions())
            return 0
        }

        let restoreState = Console.enableRawMode()
        Console.write(Console.altScreenEnter + Console.hideCursor)
        defer {
            Console.write(Console.showCursor + Console.altScreenExit)
            Console.restore(restoreState)
        }

        var sessions: [[String: Any]] = []
        var selected = 0
        var preview: [String] = []
        var previewID: String?
        var status = ""
        var lastPreviewRefresh = Date.distantPast

        func refreshSessions() {
            sessions = fetchSessions()
            if selected >= sessions.count { selected = max(0, sessions.count - 1) }
        }

        func refreshPreview(force: Bool) {
            guard sessions.indices.contains(selected),
                  let id = sessions[selected]["id"] as? String else {
                preview = []
                previewID = nil
                return
            }
            let size = Console.size()
            let rows = max(minPreviewRows, size.rows - headerRows - footerRows - sessions.count - 4)
            if !force, previewID == id, Date().timeIntervalSince(lastPreviewRefresh) < 0.7 {
                return
            }
            lastPreviewRefresh = Date()
            preview = fetchPreview(id: id, rows: rows)
            previewID = id
        }

        refreshSessions()
        refreshPreview(force: true)
        draw(sessions: sessions, selected: selected, preview: preview, status: status)

        while true {
            // Blocking wait with a timeout so the preview stays live without
            // hammering the socket.
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 800)

            if ready == 0 {
                refreshSessions()
                refreshPreview(force: false)
                draw(sessions: sessions, selected: selected, preview: preview, status: status)
                continue
            }
            guard ready > 0 else {
                if errno == EINTR { continue }
                return 1
            }

            let key = Console.readBytes(max: 8)
            guard let first = key.first else { continue }

            switch first {
            case UInt8(ascii: "q"), 0x03:
                return 0

            case UInt8(ascii: "j"):
                if selected < sessions.count - 1 { selected += 1 }
                refreshPreview(force: true)
                draw(sessions: sessions, selected: selected, preview: preview, status: status)

            case UInt8(ascii: "k"):
                if selected > 0 { selected -= 1 }
                refreshPreview(force: true)
                draw(sessions: sessions, selected: selected, preview: preview, status: status)

            case UInt8(ascii: "r"):
                refreshSessions()
                refreshPreview(force: true)
                status = "refreshed"
                draw(sessions: sessions, selected: selected, preview: preview, status: status)

            case UInt8(ascii: "n"):
                status = createSession()
                refreshSessions()
                refreshPreview(force: true)
                draw(sessions: sessions, selected: selected, preview: preview, status: status)

            case 0x0D, 0x0A:
                guard sessions.indices.contains(selected),
                      let id = sessions[selected]["id"] as? String else { continue }
                // Hand the terminal to the session, then come back here.
                Console.write(Console.showCursor + Console.altScreenExit)
                Console.restore(restoreState)
                if let client = try? ControlClient() {
                    _ = AttachSession(client: client, paneID: id, resize: true).run()
                }
                _ = Console.enableRawMode()
                Console.write(Console.altScreenEnter + Console.hideCursor)
                refreshSessions()
                status = "back in openowl"
                refreshPreview(force: true)
                draw(sessions: sessions, selected: selected, preview: preview, status: status)

            case 0x1B:
                guard key.count >= 3, key[1] == UInt8(ascii: "[") else { break }
                if key[2] == UInt8(ascii: "B"), selected < sessions.count - 1 {
                    selected += 1
                    refreshPreview(force: true)
                    draw(sessions: sessions, selected: selected, preview: preview, status: status)
                } else if key[2] == UInt8(ascii: "A"), selected > 0 {
                    selected -= 1
                    refreshPreview(force: true)
                    draw(sessions: sessions, selected: selected, preview: preview, status: status)
                }

            default:
                break
            }
        }
    }

    // MARK: - Drawing

    private static func draw(sessions: [[String: Any]], selected: Int, preview: [String], status: String) {
        let size = Console.size()
        let width = max(size.cols, 40)

        var lines: [String] = []
        let running = sessions.filter { ($0["status"] as? String) == "running" }.count
        let clock = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        let title = "  openOwl  ·  \(sessions.count) sessions  ·  \(running) running"
        lines.append(Console.bold(title) + spaces(width - Render.plain(title).count - clock.count - 2) + Console.dim(clock))
        lines.append(Console.dim(String(repeating: "─", count: width)))

        if sessions.isEmpty {
            lines.append("")
            if let problem = connectionProblem {
                lines.append("  " + Console.color(31, "连不上 openOwl"))
                for line in problem.components(separatedBy: "\n") {
                    lines.append("  " + Console.dim(line))
                }
                lines.append("")
                lines.append("  " + Console.dim("修好后按 r 重试"))
            } else {
                lines.append("  " + Console.dim("no sessions — press n to start one"))
            }
        } else {
            var currentTab: String?
            for (index, session) in sessions.enumerated() {
                let tab = session["tab"] as? String ?? ""
                if tab != currentTab {
                    currentTab = tab
                    lines.append("")
                    lines.append("  " + Console.color(36, tab))
                }
                lines.append(row(for: session, selected: index == selected, width: width))
            }
        }

        // Preview box fills whatever is left.
        let used = lines.count + headerRows + footerRows
        let previewSpace = max(0, size.rows - used)
        if previewSpace > 1 {
            lines.append(Console.dim(String(repeating: "─", count: width)))
            let body = preview
                .map { Render.plain($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .suffix(previewSpace - 1)
            if body.isEmpty {
                lines.append("  " + Console.dim("preview appears once the pane has output"))
            } else {
                for line in body {
                    lines.append("  " + String(line.prefix(width - 4)))
                }
            }
        }

        lines.append(Console.dim(String(repeating: "─", count: width)))
        if status.isEmpty {
            lines.append("  " + Console.dim("j/k move   ⏎ attach   n new   r refresh   q quit"))
        } else {
            lines.append("  " + Console.dim("j/k move   ⏎ attach   n new   r refresh   q quit") + "   " + Console.color(33, status))
        }

        Console.write(Console.cursorHome + Console.clear + lines.joined(separator: "\r\n"))
    }

    private static func row(for session: [String: Any], selected: Bool, width: Int) -> String {
        let status = session["status"] as? String ?? "?"
        let badge = status == "running" ? Console.color(32, "●") : Console.dim("○")
        let process = session["foreground"] as? String ?? "shell"
        let cwd = session["cwd"] as? String ?? ""
        let shortCwd = cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~")

        var text = "    \(badge) \(Render.pad(process, 12)) \(Render.pad(status, 9)) \(shortCwd)"
        text = String(text.prefix(width - 1))
        if selected {
            return Console.reverse(Render.pad(text, width))
        }
        return text
    }

    private static func spaces(_ count: Int) -> String {
        String(repeating: " ", count: max(0, count))
    }

    // MARK: - Server calls

    /// Last connection problem, surfaced in the panel so an empty list is never
    /// mistaken for "no sessions".
    private(set) static var connectionProblem: String?

    static func fetchSessions() -> [[String: Any]] {
        do {
            let client = try ControlClient()
            guard let reply = client.request(["op": "list"]),
                  let sessions = reply["sessions"] as? [[String: Any]] else {
                connectionProblem = "openOwl did not answer the session list request"
                return []
            }
            connectionProblem = nil
            return sessions
        } catch let error as ControlError {
            connectionProblem = error.description + "\n  → " + error.hint
            return []
        } catch {
            connectionProblem = "cannot reach openOwl: \(error)"
            return []
        }
    }

    private static func fetchPreview(id: String, rows: Int) -> [String] {
        guard let client = try? ControlClient(),
              let reply = client.request(["op": "preview", "id": id, "rows": rows]),
              let lines = reply["lines"] as? [String] else {
            return []
        }
        return lines
    }

    private static func createSession() -> String {
        guard let client = try? ControlClient(),
              let reply = client.request(["op": "new"]),
              reply["ok"] as? Bool == true else {
            return "could not start a session"
        }
        return "new session started"
    }

    static func printSessions(_ sessions: [[String: Any]]) {
        for line in Render.sessionsTable(sessions) {
            print(line)
        }
    }
}
