import Darwin
import Foundation

/// `openowl` — remote session control for openOwl (REQ-010 route B).
///
/// Run it from any shell that can reach this Mac (local Terminal, SSH, or the
/// remote terminal built into UU Remote): pick a pane, continue the work.
let usage = """
openowl — control openOwl's terminal sessions from any shell

USAGE
  openowl                      interactive manager (j/k, ⏎ attach, n new, q quit)
  openowl ls [--json]          list sessions
  openowl attach <id|prefix>   mirror + type into a session (Ctrl-A d detaches)
  openowl send <id> <text>     paste text into a session (no attach)
  openowl send <id> --enter <text>   ... and press Return
  openowl new [--cwd DIR] [--cmd CMD] create a session, print its id
  openowl status               one-line summary

IDs may be given as any unambiguous prefix of the session UUID.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("openowl: " + message + "\n").utf8))
    exit(1)
}

func connect() -> ControlClient {
    guard let client = ControlClient() else {
        fail("cannot reach openOwl at \(ControlClient.defaultSocketPath) — is openOwl running?")
    }
    return client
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

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    exit(ManagerTUI.run())
}

switch arguments[0] {
case "ls", "list":
    let sessions = ManagerTUI.fetchSessions()
    if arguments.contains("--json") {
        let data = try? JSONSerialization.data(
            withJSONObject: sessions,
            options: [.prettyPrinted, .sortedKeys]
        )
        print(String(decoding: data ?? Data("[]".utf8), as: UTF8.self))
    } else if sessions.isEmpty {
        print("no sessions — open a project in openOwl first")
    } else {
        ManagerTUI.printSessions(sessions)
    }

case "attach":
    guard arguments.count >= 2 else { fail("usage: openowl attach <id|prefix>") }
    let sessions = ManagerTUI.fetchSessions()
    guard let id = resolve(paneID: arguments[1], in: sessions) else {
        fail("no session matching '\(arguments[1])'")
    }
    let client = connect()
    exit(AttachSession(client: client, paneID: id, resize: true).run())

case "send":
    guard arguments.count >= 3 else { fail("usage: openowl send <id> [--enter] <text>") }
    let client = connect()
    let sessions = ManagerTUI.fetchSessions()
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
