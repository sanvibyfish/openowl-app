import Darwin
import Foundation

/// Interactive session manager: list panes, pick one, attach, come back.
enum ManagerTUI {
    static func run() -> Int32 {
        guard Console.isTTY else {
            // Piped output: behave like `openowl ls` so scripts and CI work.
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
        var message = ""

        func refresh() {
            sessions = fetchSessions()
            if selected >= sessions.count { selected = max(0, sessions.count - 1) }
        }
        refresh()

        while true {
            render(sessions: sessions, selected: selected, message: message)
            let key = Console.readBytes(max: 8)
            message = ""
            guard let first = key.first else { continue }

            switch first {
            case UInt8(ascii: "q"), 0x03: // q / Ctrl-C
                return 0
            case UInt8(ascii: "j"), 0x0E: // j / Ctrl-N
                if selected < sessions.count - 1 { selected += 1 }
            case UInt8(ascii: "k"), 0x10: // k / Ctrl-P
                if selected > 0 { selected -= 1 }
            case UInt8(ascii: "r"):
                refresh()
                message = "refreshed"
            case UInt8(ascii: "n"):
                if let client = ControlClient(), let reply = client.request(["op": "new"]),
                   let id = reply["id"] as? String {
                    message = "created \(id.prefix(8))"
                    refresh()
                } else {
                    message = "could not create a session"
                }
            case 0x0D, 0x0A: // Enter
                guard sessions.indices.contains(selected),
                      let id = sessions[selected]["id"] as? String else { continue }
                Console.write(Console.altScreenExit + Console.showCursor)
                Console.restore(restoreState)
                if let client = ControlClient() {
                    _ = AttachSession(client: client, paneID: id, resize: true).run()
                }
                restoreState.map { _ in }
                _ = Console.enableRawMode()
                Console.write(Console.altScreenEnter + Console.hideCursor)
                refresh()
                message = "detached"
            case 0x1B: // escape sequence (arrow keys): [A / [B
                if key.count >= 3, key[1] == UInt8(ascii: "[") {
                    if key[2] == UInt8(ascii: "B"), selected < sessions.count - 1 { selected += 1 }
                    if key[2] == UInt8(ascii: "A"), selected > 0 { selected -= 1 }
                }
            default:
                break
            }
        }
    }

    private static func render(sessions: [[String: Any]], selected: Int, message: String) {
        var lines: [String] = []
        lines.append(Console.bold("openOwl sessions") + Console.dim("   j/k move   ⏎ attach   n new   r refresh   q quit"))
        lines.append("")
        if sessions.isEmpty {
            lines.append(Console.dim("no sessions — open a project in openOwl first"))
        } else {
            lines.append(contentsOf: Render.sessionsTable(sessions, highlight: selected))
        }
        if !message.isEmpty {
            lines.append("")
            lines.append(Console.dim(message))
        }
        Console.write(Console.cursorHome + Console.clear + lines.joined(separator: "\r\n"))
    }

    static func fetchSessions() -> [[String: Any]] {
        guard let client = ControlClient(),
              let reply = client.request(["op": "list"]),
              let sessions = reply["sessions"] as? [[String: Any]] else {
            return []
        }
        return sessions
    }

    static func printSessions(_ sessions: [[String: Any]]) {
        for line in Render.sessionsTable(sessions) {
            print(line)
        }
    }
}
