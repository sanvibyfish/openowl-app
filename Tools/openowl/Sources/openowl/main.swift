import Darwin
import Foundation

/// `openowl` — pick up openOwl's sessions from any shell (REQ-010 route B).
///
/// Open it from any shell that can reach this Mac: local Terminal, ssh/mosh, or
/// the remote terminal built into UU Remote. A bare `openowl` lands in the pane
/// focused on the desktop; the panel is one Ctrl-A s away.
let usage = """
openowl — 在任意 shell 里接管 openOwl 的会话

  openowl                直接接管桌面上当前聚焦的 pane（没有就打开面板）
  openowl panel          打开会话面板
  openowl attach <id>    直接接管一个 pane（面板里按 ⏎ 等价）

面板里：j/k 或 ↑↓ 移动，⏎ 接管，n 新建，r 刷新，q 退出。
接管中用 Ctrl-A s 切换会话（打开面板），Ctrl-A d 离开，会话继续跑。

脚本/自动化另有：ls [--json]、send、new、status。
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("openowl: " + message + "\n").utf8))
    exit(1)
}

func connect() -> ControlClient {
    do {
        return try ControlClient()
    } catch let error as ControlError {
        fail(error.description + "\n  → " + error.hint)
    } catch {
        fail("cannot reach openOwl: \(error)")
    }
}

func resolve(paneID raw: String, in sessions: [[String: Any]]) -> String? {
    let lower = raw.lowercased()
    let matches = sessions.compactMap { session -> String? in
        guard let id = session["id"] as? String else { return nil }
        return id.lowercased().hasPrefix(lower) ? id : nil
    }
    if matches.count == 1 { return matches[0] }
    if matches.isEmpty, sessions.contains(where: { ($0["id"] as? String) == raw }) { return raw }
    if matches.count > 1 {
        fail("ambiguous id prefix '\(raw)' (\(matches.count) matches)")
    }
    return nil
}

/// Attach a pane; Ctrl-A s inside it continues in the panel.
func attachThenMaybePanel(_ id: String) -> Never {
    let session = AttachSession(client: connect(), paneID: id, resize: true)
    let code = session.run()
    exit(session.switchRequested ? ManagerTUI().run() : code)
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    // Without a tty there is nothing to attach to; the panel prints the list.
    if Console.isTTY, let id = SessionQuery.activePaneID(in: SessionQuery.list(), excluding: SessionQuery.ownPaneID) {
        attachThenMaybePanel(id)
    }
    exit(ManagerTUI().run())
}

switch arguments[0] {
case "ls", "list":
    let sessions = SessionQuery.list()
    if arguments.contains("--json") {
        let data = try? JSONSerialization.data(
            withJSONObject: sessions,
            options: [.prettyPrinted, .sortedKeys]
        )
        print(String(decoding: data ?? Data("[]".utf8), as: UTF8.self))
    } else if sessions.isEmpty {
        print("no sessions — open a project in openOwl first")
    } else {
        SessionQuery.printTable(sessions)
    }

case "attach":
    guard arguments.count >= 2 else { fail("usage: openowl attach <id|prefix>") }
    let sessions = SessionQuery.list()
    guard let id = resolve(paneID: arguments[1], in: sessions) else {
        fail("no session matching '\(arguments[1])'")
    }
    if id.caseInsensitiveCompare(SessionQuery.ownPaneID ?? "") == .orderedSame {
        fail("that is the pane you're typing in — pick another one (openowl panel)")
    }
    attachThenMaybePanel(id)

case "panel":
    exit(ManagerTUI().run())

case "send":
    guard arguments.count >= 3 else { fail("usage: openowl send <id> [--enter] <text>") }
    let client = connect()
    let sessions = SessionQuery.list()
    guard let id = resolve(paneID: arguments[1], in: sessions) else {
        fail("no session matching '\(arguments[1])'")
    }
    var text = arguments[2...].joined(separator: " ")
    var submit = false
    if arguments[2] == "--enter" {
        submit = true
        text = arguments.dropFirst(3).joined(separator: " ")
    }
    let reply = client.request([
        "op": "send",
        "id": id,
        "text": text,
        "submit": submit
    ])
    if reply?["ok"] as? Bool != true {
        fail("send failed: \(reply?["error"] ?? "unknown")")
    }

case "new":
    var cwd: String?
    var command: String?
    var index = 1
    while index < arguments.count {
        switch arguments[index] {
        case "--cwd":
            index += 1
            if index < arguments.count { cwd = arguments[index] }
        case "--cmd":
            index += 1
            if index < arguments.count { command = arguments[index] }
        default:
            fail("unknown flag \(arguments[index])")
        }
        index += 1
    }
    let client = connect()
    var request: [String: Any] = ["op": "new"]
    if let cwd { request["cwd"] = cwd }
    if let command { request["command"] = command }
    guard let reply = client.request(request), let id = reply["id"] as? String else {
        fail("could not create a session")
    }
    print(id)

case "status":
    let client = connect()
    guard let reply = client.request(["op": "status"]),
          let summary = reply["summary"] as? [String: Any] else {
        fail("status failed")
    }
    let total = summary["total"] as? Int ?? 0
    let running = summary["running"] as? Int ?? 0
    print("\(total) sessions · \(running) running · \(total - running) idle")

case "help", "-h", "--help":
    print(usage)

default:
    fail("unknown command '\(arguments[0])'\n\n" + usage)
}
