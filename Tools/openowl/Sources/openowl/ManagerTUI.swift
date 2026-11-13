import Darwin
import Foundation

/// The remote session panel.
///
/// Deliberately shaped like openOwl itself: a project sidebar, the selected
/// project's sessions, a live preview, and a status bar — inside a terminal.
/// Keyboard and mouse both work (a tap on a phone becomes a click).
final class ManagerTUI {
    private struct Session {
        let id: String
        let project: String
        let tab: String
        let index: Int
        let title: String?
        let cwd: String?
        let foreground: String?
        let agent: String?
        let status: String
        let cols: Int
        let rows: Int
        let active: Bool
    }

    private struct Group {
        let name: String
        var sessions: [Session]
    }


    private var groups: [Group] = []
    private var selected = 0                 // index into flattened sessions
    private var preview: [String] = []
    private var previewLines = 8
    private var previewFor: String?
    private var previewAt = Date.distantPast
    private var status = ""
    private var problem: String?
    private var host = ""

    private var sessions: [Session] { groups.flatMap(\.sessions) }

    // MARK: - Entry point

    func run() -> Int32 {
        guard Console.isTTY else {
            refresh()
            printList()
            return 0
        }

        let restore = Console.enableRawMode()
        installWindowSignal()
        Console.write(Console.altScreenEnter + Console.hideCursor + Console.disableAutowrap)
        defer {
            Console.write(Console.enableAutowrap + Console.showCursor + Console.altScreenExit)
            Console.restore(restore)
            // Drop anything the terminal queued while we owned the pty; otherwise
            // the shell receives those bytes as if they were typed.
            tcflush(STDIN_FILENO, TCIFLUSH)
        }

        refresh(forcePreview: true)
        draw()

        while true {
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 700)

            if Self.windowChanged {
                Self.windowChanged = false
                lastFrameSignature = ""
                draw()
                continue
            }

            if ready == 0 {
                refresh()
                draw()
                continue
            }
            guard ready > 0 else {
                if errno == EINTR { continue }
                return 1
            }

            let bytes = Console.readBytes(max: 64)
            // EOF (stdin closed) or a read error: leave instead of spinning on a
            // permanently readable fd.
            if bytes.isEmpty { return 0 }
            if let key = bytes.first {
                handle(key: key, bytes: bytes)
            }
            draw()
        }
    }

    // MARK: - Input

    private func handle(key: UInt8, bytes: [UInt8]) {
        switch key {
        case UInt8(ascii: "q"), 0x03:
            exit(0)

        case UInt8(ascii: "j"):
            moveSelection(by: 1)
        case UInt8(ascii: "k"):
            moveSelection(by: -1)

        case UInt8(ascii: "l"):
            moveProject(by: 1)
        case UInt8(ascii: "h"):
            moveProject(by: -1)

        case UInt8(ascii: "r"):
            refresh(forcePreview: true)
            status = "refreshed"

        case UInt8(ascii: "n"):
            status = createSession()
            refresh(forcePreview: true)

        case 0x0D, 0x0A:
            attachSelected()

        case 0x1B:
            // Arrow keys: ESC [ A/B/C/D
            guard bytes.count >= 3, bytes[1] == UInt8(ascii: "[") else { break }
            switch bytes[2] {
            case UInt8(ascii: "B"): moveSelection(by: 1)
            case UInt8(ascii: "A"): moveSelection(by: -1)
            case UInt8(ascii: "C"): moveProject(by: 1)
            case UInt8(ascii: "D"): moveProject(by: -1)
            default: break
            }

        default:
            break
        }
    }

    private func moveSelection(by delta: Int) {
        guard !sessions.isEmpty else { return }
        let next = min(max(selected + delta, 0), sessions.count - 1)
        guard next != selected else { return }
        selected = next
        refreshPreview(force: true)
    }

    private func moveProject(by delta: Int) {
        guard !groups.isEmpty, !sessions.isEmpty else { return }
        let currentProject = sessions[min(selected, sessions.count - 1)].project
        let currentIndex = groups.firstIndex { $0.name == currentProject } ?? 0
        let nextIndex = min(max(currentIndex + delta, 0), groups.count - 1)
        selectFirstSession(inProject: nextIndex)
    }

    private func selectFirstSession(inProject index: Int) {
        guard groups.indices.contains(index) else { return }
        var offset = 0
        for group in groups {
            if group.name == groups[index].name, let first = group.sessions.first {
                if let flat = sessions.firstIndex(where: { $0.id == first.id }) {
                    selected = flat
                } else {
                    selected = offset
                }
                refreshPreview(force: true)
                return
            }
            offset += group.sessions.count
        }
    }

    private func attachSelected() {
        guard sessions.indices.contains(selected) else { return }
        let session = sessions[selected]
        guard !isOwnPane(session) else {
            status = "这是你正在用的终端，不能接管自己"
            return
        }
        Console.write(Console.showCursor + Console.altScreenExit)
        Console.restore(rawState)
        tcflush(STDIN_FILENO, TCIFLUSH)
        dropClient()
        if let attachClient = try? ControlClient() {
            _ = AttachSession(client: attachClient, paneID: session.id, resize: true).run()
        }
        rawState = Console.enableRawMode()
        Console.write(Console.altScreenEnter + Console.hideCursor)
        lastFrameSignature = ""
        refresh(forcePreview: true)
        status = "back in openowl"
    }

    private var rawState: termios?
    private static var windowChanged = false

    private func installWindowSignal() {
        signal(SIGWINCH) { _ in
            ManagerTUI.windowChanged = true
        }
    }
    /// One long-lived connection for the whole panel session. Opening a socket
    /// per request (as the first version did) burned fds and flooded the app log.
    private var client: ControlClient?
    /// Signature of the last painted frame; identical frames are skipped so an
    /// idle panel doesn't flicker every poll interval.
    private var lastFrameSignature = ""

    // MARK: - Data

    /// Reuse the connection; only reconnect when it actually broke.
    private func currentClient() throws -> ControlClient {
        if let client { return client }
        let fresh = try ControlClient()
        client = fresh
        if let hello = fresh.request(["op": "hello"]), let name = hello["host"] as? String {
            host = name
        }
        return fresh
    }

    private func dropClient() {
        client = nil
    }

    private func refresh(forcePreview: Bool = false) {
        do {
            let client = try currentClient()
            guard let reply = client.request(["op": "list"]),
                  let raw = reply["sessions"] as? [[String: Any]] else {
                problem = "openOwl did not answer the session list request"
                groups = []
                return
            }
            problem = nil
            groups = makeGroups(raw)
            if selected >= sessions.count { selected = max(0, sessions.count - 1) }
        } catch let error as ControlError {
            problem = error.description + "\n" + error.hint
            groups = []
            dropClient()
        } catch {
            problem = "cannot reach openOwl: \(error)"
            groups = []
            dropClient()
        }
        refreshPreview(force: forcePreview)
    }

    private func makeGroups(_ raw: [[String: Any]]) -> [Group] {
        var order: [String] = []
        var buckets: [String: [Session]] = [:]
        for entry in raw {
            guard let id = entry["id"] as? String else { continue }
            let project = entry["project"] as? String ?? "Sessions"
            let session = Session(
                id: id,
                project: project,
                tab: entry["tab"] as? String ?? "",
                index: entry["tabIndex"] as? Int ?? 0,
                title: entry["title"] as? String,
                cwd: entry["cwd"] as? String,
                foreground: entry["foreground"] as? String,
                agent: entry["agent"] as? String,
                status: entry["status"] as? String ?? "idle",
                cols: entry["cols"] as? Int ?? 0,
                rows: entry["rows"] as? Int ?? 0,
                active: entry["active"] as? Bool ?? false
            )
            if buckets[project] == nil {
                order.append(project)
                buckets[project] = []
            }
            buckets[project]?.append(session)
        }
        return order.map { Group(name: $0, sessions: buckets[$0] ?? []) }
    }

    private func refreshPreview(force: Bool) {
        guard sessions.indices.contains(selected) else {
            preview = []
            previewFor = nil
            return
        }
        let session = sessions[selected]
        guard !isOwnPane(session) else {
            // Previewing ourselves would draw the panel inside the panel.
            preview = ["  (这是你正在用的终端，选别的会话接管)"]
            previewFor = session.id
            return
        }
        if !force, previewFor == session.id,
           Date().timeIntervalSince(previewAt) < 0.6 {
            return
        }
        previewAt = Date()
        previewFor = session.id
        guard let client = try? currentClient(),
              let reply = client.request([
                "op": "preview",
                "id": session.id,
                "rows": max(4, previewLines)
              ]),
              let lines = reply["lines"] as? [String] else {
            preview = []
            dropClient()
            return
        }
        preview = lines
    }

    private func isOwnPane(_ session: Session) -> Bool {
        session.id.caseInsensitiveCompare(SessionQuery.ownPaneID ?? "") == .orderedSame
    }

    private func createSession() -> String {
        guard let client = try? currentClient(),
              let reply = client.request(["op": "new"]),
              reply["ok"] as? Bool == true else {
            return "could not start a session"
        }
        return "new session started"
    }

    private func printList() {
        for group in groups {
            print(group.name)
            for session in group.sessions {
                print("  \(session.status == "running" ? "●" : "○") \(session.foreground ?? "shell")  \(session.cwd ?? "")")
            }
        }
    }

    // MARK: - Drawing

    private func draw() {
        let size = Console.size()
        guard size.cols >= 24, size.rows >= 8 else {
            let text = "终端太小（\(size.cols)x\(size.rows)），请放大窗口"
            Console.write(Console.cursorHome + Console.clear + text)
            lastFrameSignature = "tiny:\(size.cols)x\(size.rows)"
            return
        }
        let width = size.cols
        let height = size.rows
        // Column math, from the box chrome upward:
        //   wide:   │ sidebar │ content │   -> sidebar + content = width - 3
        //   narrow: │ content │             -> content = width - 2
        let sidebarInner = width >= 76 ? min(26, max(18, width / 4)) : 0
        let contentInner = sidebarInner > 0 ? width - 3 - sidebarInner : width - 2
        let innerWidth = max(10, width - 2)
        let bodyHeight = max(3, height - 4)

        var out: [String] = []
        out.append(boxTop(width: width, title: "openOwl"))
        out.append("│" + pad("", innerWidth) + "│")

        // Body rows: sidebar | sessions | preview. The list takes only what it
        // needs so the preview gets the remaining rows instead of a fixed half.
        let groupRows = sidebarInner > 0 ? 0 : (groups.count * 2)
        let neededRows = 1 + sessions.count + groupRows
        let listHeight = min(max(neededRows, 3), max(3, bodyHeight - 6))
        previewLines = max(3, bodyHeight - listHeight - 2)
        var sidebar: [String] = []
        var content: [String] = []

        let currentProject = sessions.indices.contains(selected) ? sessions[selected].project : nil
        if sidebarInner > 0 {
            sidebar.append(fit(" 项目", width: sidebarInner, bold: true))
            for group in groups {
                if out.count + sidebar.count - 1 + 2 >= listHeight + 3 { break }
                let marker = group.name == currentProject ? "▸" : " "
                var line = "\(marker) \(group.name)"
                if group.sessions.contains(where: { $0.status == "running" }) { line += " ●" }
                sidebar.append(fit(" " + line, width: sidebarInner,
                                   selected: group.name == currentProject))
            }
        }

        // Session rows for the selected project (fall back to everything).
        let visible = groups.first(where: { $0.name == currentProject })?.sessions ?? sessions
        if sidebarInner == 0 {
            var chips = ""
            for group in groups {
                let selectedChip = group.name == currentProject
                let label = "\(group.name) \(group.sessions.count)"
                chips += (chips.isEmpty ? " " : "  ") + (selectedChip ? "[\(label)]" : label)
            }
            content.append(fit(chips, width: contentInner, bold: true))
        } else {
            content.append(fit(" \(currentProject ?? "sessions")", width: contentInner, bold: true))
        }
        if sidebarInner > 0 {
            // Wide: the sidebar already says which project we are in.
            for session in visible {
                let rawIndex = sessions.firstIndex(where: { $0.id == session.id }) ?? 0
                if content.count >= listHeight { break }
                content.append(sessionRow(session, width: contentInner, highlighted: rawIndex == selected))
            }
            if visible.isEmpty {
                content.append(fit("   没有可接管的 pane", width: contentInner, dim: true))
            }
        } else {
            // Narrow: no sidebar, so list every pane and separate projects
            // inline. Hiding other projects' panes here is what made it look
            // like only the current session existed.
            var lastProject: String?
            for (rawIndex, session) in sessions.enumerated() {
                if content.count >= listHeight { break }
                if session.project != lastProject {
                    lastProject = session.project
                    if content.count > 1 { content.append(fit("", width: contentInner)) }
                    content.append(fit(" \(session.project)", width: contentInner, dim: true))
                    if content.count >= listHeight { break }
                }
                content.append(sessionRow(session, width: contentInner, highlighted: rawIndex == selected))
            }
            if sessions.isEmpty {
                content.append(fit("   没有可接管的 pane", width: contentInner, dim: true))
            }
        }

        let bodyRows = max(sidebar.count, content.count, listHeight)
        for row in 0..<bodyRows {
            let right = row < content.count ? content[row] : pad("", contentInner)
            if sidebarInner > 0 {
                let left = row < sidebar.count ? sidebar[row] : pad("", sidebarInner)
                out.append("│" + left + "│" + right + "│")
            } else {
                out.append("│" + right + "│")
            }
        }

        // Preview block.
        let session = sessions.indices.contains(selected) ? sessions[selected] : nil
        var header = " 预览"
        if let session {
            header += "   \(session.cols)×\(session.rows)"
            if let agent = session.agent {
                header += "   \(agent)"
            } else if let foreground = session.foreground {
                header += "   \(foreground)"
            }
        }
        out.append("├" + String(repeating: "─", count: innerWidth) + "┤")
        out.append("│" + fit(header, width: innerWidth, bold: true) + "│")

        var trimmed = preview.map { Render.trimmingTrailingSpaces(Render.plain($0)) }
        while trimmed.last?.isEmpty == true { trimmed.removeLast() }
        while trimmed.first?.isEmpty == true { trimmed.removeFirst() }
        if trimmed.isEmpty {
            for _ in 0..<max(1, previewLines - 1) {
                out.append("│" + pad("", innerWidth) + "│")
            }
            if problem != nil {
                // The error already replaced the session list; keep the preview quiet.
            } else {
                out.append("│" + fit("  (这个 pane 还没有输出)", width: innerWidth, dim: true) + "│")
            }
        } else {
            let body = trimmed.suffix(max(1, previewLines - 1))
            for line in body {
                out.append("│" + fit(" " + line, width: innerWidth, dim: true) + "│")
            }
        }

        // Status bar. Key hints shrink with the viewport instead of being cut off.
        out.append("├" + String(repeating: "─", count: innerWidth) + "┤")
        let keys: String
        switch width {
        case ..<56: keys = " j/k ⏎ n r q"
        case ..<80: keys = " j/k 会话  ⏎ 接管  n 新建  q 退出"
        default: keys = " j/k 会话   h/l 项目   ⏎ 接管   n 新建   r 刷新   q 退出"
        }
        var left = keys
        if let problem {
            left = " " + problem.replacingOccurrences(of: "\n", with: " · ")
        } else if !status.isEmpty {
            left = keys + "   " + status
        }
        let right = (host.isEmpty || width < 72) ? "" : host + " "
        out.append("│" + fit(left, width: innerWidth - right.count, dim: true) + right + "│")
        out.append(boxBottom(width: width))

        // Hard clamp: one row too many scrolls the terminal, which looks like the
        // panel is looping. One column too wide wraps every line.
        out = out.prefix(height).map { line in
            Render.pad(line, width)
        }
        let signature = "\(width)x\(height):" + out.joined(separator: "\n")
        guard signature != lastFrameSignature else { return }
        lastFrameSignature = signature
        Console.write(Console.cursorHome + Console.clear + out.joined(separator: "\r\n"))
    }

    private func sessionRow(_ session: Session, width: Int, highlighted: Bool) -> String {
        let badge = session.status == "running" ? "●" : "○"
        let name = session.agent ?? session.foreground ?? "shell"
        var text = " \(badge) \(Render.pad(name, 10))"
        let cwd = (session.cwd ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
        if !cwd.isEmpty { text += " " + cwd }
        if session.active { text += " ⊕" }

        let line = fit(text, width: width)
        return highlighted ? Console.selectionBar(line, width: width) : line
    }

    private func boxTop(width: Int, title: String) -> String {
        let label = "─ \(title) "
        let rest = max(0, width - 2 - Render.plain(label).count)
        return "┌" + label + String(repeating: "─", count: rest) + "┐"
    }

    private func boxBottom(width: Int) -> String {
        "└" + String(repeating: "─", count: max(0, width - 2)) + "┘"
    }

    private func pad(_ text: String, _ width: Int) -> String {
        Render.pad(text, width)
    }

    private func fit(_ text: String, width: Int, bold: Bool = false, dim: Bool = false, selected: Bool = false) -> String {
        var body = Render.pad(text, width)
        if bold { body = Console.bold(body) }
        if dim { body = Console.dim(body) }
        if selected { body = Console.selectionBar(body, width: width) }
        return body
    }
}
