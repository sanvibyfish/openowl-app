import AppKit
import Darwin
import Foundation

/// Release switch for remote sessions (REQ-010). Off for 1.2.0: the control
/// server doesn't start, panes don't get the `openowl` env vars, and the
/// Settings page, sidebar row and palette command are hidden. The code stays
/// for the iOS app (REQ-012).
enum RemoteAccess {
    static let isEnabled = false
}

/// Unix-socket control server that lets a remote client (SSH terminal, UU Remote
/// "remote terminal", future native app) list panes, mirror a pane's screen and
/// type into it. See docs/requirements/REQ-010-remote-session.md.
///
/// Design constraints:
/// - Everything runs on the main thread; libghostty surfaces are main-thread only.
/// - The socket lives at `~/Library/Application Support/com.openowl.app/control.sock`
///   with 0600 permissions, so only the same user can talk to it.
/// - Output to clients is a VT snapshot per frame (`ghostty_surface_format_vt`),
///   input is raw bytes (`ghostty_surface_input_raw`) or paste
///   (`ghostty_surface_paste_text`).
@MainActor
final class RemoteControlServer {
    /// JSON line protocol versions this server speaks.
    static let protocolVersion = 1

    static var socketPath: String {
        // Overridable so a second instance (tests, dev builds) doesn't fight the
        // real one for the socket.
        if let override = ProcessInfo.processInfo.environment["OPENOWL_CONTROL_SOCKET"],
           !override.isEmpty {
            return override
        }
        let dir = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!.appendingPathComponent("com.openowl.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if DEBUG
        // A dev build runs next to the installed app; its own socket keeps the
        // two from refusing to start or taking over each other's panes.
        return dir.appendingPathComponent("control-dev.sock").path
        #else
        return dir.appendingPathComponent("control.sock").path
        #endif
    }

    /// Snapshot cadence. Fast enough to feel live, slow enough to keep SSH/mobile
    /// links cheap; identical frames are dropped.
    private static let snapshotInterval: TimeInterval = 1.0 / 8.0

    /// UserDefaults key for Settings › Remote access › Pin desktop size. When on,
    /// attach leaves the pty at the desktop size and the client only watches.
    nonisolated static let pinDesktopSizeKey = "openowl.remote.pinDesktopSize"

    private weak var workspace: TerminalWorkspaceStore?
    private weak var ghostty: GhosttyAppManager?
    private weak var projects: ProjectStore?
    private weak var agents: AgentStatusStore?
    private let takeovers: RemoteTakeoverLog

    private var listenFD: Int32 = -1
    private var listenSource: DispatchSourceRead?
    private var clients: [Int32: Client] = [:]
    private var pumpTimer: Timer?
    private var isRunning = false

    init(
        workspace: TerminalWorkspaceStore,
        ghostty: GhosttyAppManager,
        projects: ProjectStore,
        agents: AgentStatusStore,
        takeovers: RemoteTakeoverLog
    ) {
        self.workspace = workspace
        self.ghostty = ghostty
        self.projects = projects
        self.agents = agents
        self.takeovers = takeovers
    }

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        let path = Self.socketPath
        AppLogger.log("remote", "start requested path=%@", path)

        // A previous instance may have left the socket behind. Only take it over
        // when nothing answers: stealing the socket from a live instance would
        // silently break its clients.
        if isSocketServing(path: path) {
            AppLogger.log("remote", "another openOwl instance owns %@; not starting", path)
            return
        }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            AppLogger.log("remote", "socket() failed errno=%d", errno)
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            AppLogger.log("remote", "socket path too long: %@", path)
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }

        let bindResult = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            AppLogger.log("remote", "bind failed errno=%d path=%@", errno, path)
            close(fd)
            return
        }
        chmod(path, 0o600)

        guard listen(fd, 8) == 0 else {
            AppLogger.log("remote", "listen failed errno=%d", errno)
            close(fd)
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptConnections() }
        }
        source.resume()
        listenSource = source

        let timer = Timer(timeInterval: Self.snapshotInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pump() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pumpTimer = timer

        isRunning = true
        AppLogger.log("remote", "control socket ready at %@", path)
    }

    /// True when a unix socket at `path` accepts connections.
    private func isSocketServing(path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }

        let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    func stop() {
        pumpTimer?.invalidate()
        pumpTimer = nil
        listenSource?.cancel()
        listenSource = nil
        for (fd, client) in clients {
            client.close()
            close(fd)
        }
        clients.removeAll()
        if listenFD >= 0 {
            close(listenFD)
            unlink(Self.socketPath)
            listenFD = -1
        }
        isRunning = false
    }

    // MARK: - Clients

    private final class Client {
        let fd: Int32
        var input = Data()
        var output = Data()
        var readSource: DispatchSourceRead?
        var writeSource: DispatchSourceWrite?
        /// Pane this client is mirroring, if any.
        var paneID: UUID?
        /// Last VT payload written, used to drop unchanged frames.
        var lastSnapshot: String?
        var seq = 0
        /// Whether this client currently owns the pty size.
        var ownsSize = false
        /// Attached without the size (Pin desktop size, or `resize: false`).
        var watchesOnly = false
        /// The attach entry in the takeover log, replayed as "left" on detach.
        var takeover: RemoteTakeover?

        init(fd: Int32) {
            self.fd = fd
        }

        func close() {
            readSource?.cancel()
            readSource = nil
            writeSource?.cancel()
            writeSource = nil
        }
    }

    private func acceptConnections() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let client = Client(fd: fd)
            clients[fd] = client

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.readClient(fd) }
            }
            source.resume()
            client.readSource = source
            AppLogger.log("remote", "client connected fd=%d", fd)
        }
    }

    private func disconnect(_ client: Client) {
        leavePane(client)
        client.close()
        clients.removeValue(forKey: client.fd)
        close(client.fd)
    }

    private func readClient(_ fd: Int32) {
        guard let client = clients[fd] else { return }
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(fd, &buffer, buffer.count)
        if count <= 0 {
            disconnect(client)
            return
        }
        client.input.append(contentsOf: buffer[0..<count])

        while let newline = client.input.firstIndex(of: 0x0A) {
            let line = client.input[..<newline]
            client.input.removeSubrange(...newline)
            guard !line.isEmpty else { continue }
            handle(line: Data(line), client: client)
        }
    }

    private func send(_ object: [String: Any], to client: Client) {
        guard JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        client.output.append(data)
        flush(client)
    }

    private func flush(_ client: Client) {
        while !client.output.isEmpty {
            let written = client.output.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return write(client.fd, base, raw.count)
            }
            if written > 0 {
                client.output.removeFirst(written)
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                // Retry when the socket drains.
                if client.writeSource == nil {
                    let source = DispatchSource.makeWriteSource(fileDescriptor: client.fd, queue: .main)
                    source.setEventHandler { [weak self, weak client] in
                        guard let self, let client else { return }
                        MainActor.assumeIsolated {
                            self.flush(client)
                            if client.output.isEmpty {
                                client.writeSource?.cancel()
                                client.writeSource = nil
                            }
                        }
                    }
                    source.resume()
                    client.writeSource = source
                }
                return
            }
            disconnect(client)
            return
        }
    }

    // MARK: - Protocol

    private func handle(line: Data, client: Client) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let op = object["op"] as? String else {
            send(["ok": false, "error": "bad request"], to: client)
            return
        }

        switch op {
        case "hello":
            send([
                "ok": true,
                "proto": Self.protocolVersion,
                "app": "openOwl",
                "host": ProcessInfo.processInfo.hostName,
                "pid": ProcessInfo.processInfo.processIdentifier
            ], to: client)

        case "list":
            send(["ok": true, "sessions": sessions()], to: client)

        case "attach":
            attach(object, to: client)

        case "detach":
            detach(client)

        case "input":
            guard let base64 = object["data"] as? String,
                  let data = Data(base64Encoded: base64) else {
                send(["ok": false, "error": "input needs base64 data"], to: client)
                return
            }
            writeRaw(data, to: client)

        case "paste":
            guard let text = object["text"] as? String else { return }
            paste(text, to: client)

        case "resize":
            let cols = object["cols"] as? Int ?? 0
            let rows = object["rows"] as? Int ?? 0
            guard cols > 0, rows > 0, client.ownsSize, let paneID = client.paneID else { return }
            _ = ghostty?.beginRemoteSize(paneID: paneID, cols: cols, rows: rows)
            sendMeta(for: paneID, to: client)

        case "send":
            guard let paneID = Self.uuid(object["id"]),
                  let surface = ghostty?.surface(for: paneID) else { return }
            let text = object["text"] as? String ?? ""
            if object["submit"] as? Bool == true {
                writeRaw(Data((text + "\r").utf8), to: surface)
            } else {
                ghostty?.pasteText(text, into: surface)
            }
            send(["ok": true], to: client)

        case "new":
            createSession(object, client: client)

        case "preview":
            guard let paneID = Self.uuid(object["id"]),
                  let lines = ghostty?.remotePreviewText(
                    for: paneID,
                    lastRows: object["rows"] as? Int ?? 12
                  ) else {
                send(["ok": false, "error": "no such session"], to: client)
                return
            }
            var payload: [String: Any] = ["ok": true, "lines": lines]
            if let foreground = ghostty?.foregroundProcessName(for: paneID) {
                payload["foreground"] = foreground
            }
            send(payload, to: client)

        case "sync":
            guard let paneID = client.paneID else {
                send(["ok": false, "error": "not attached"], to: client)
                return
            }
            pushSnapshot(for: paneID, to: client, force: true)
            sendMeta(for: paneID, to: client)

        case "status":
            send(["ok": true, "summary": sessionSummary()], to: client)

        default:
            send(["ok": false, "error": "unknown op \(op)"], to: client)
        }
    }

    private func attach(_ object: [String: Any], to client: Client) {
        guard let paneID = Self.uuid(object["id"]),
              let surface = ghostty?.surface(for: paneID) else {
            send(["ok": false, "error": "no such session"], to: client)
            return
        }

        client.paneID = paneID
        client.lastSnapshot = nil

        let cols = object["cols"] as? Int ?? 0
        let rows = object["rows"] as? Int ?? 0
        let wantsResize = object["resize"] as? Bool ?? true
        let pinDesktopSize = UserDefaults.standard.bool(forKey: Self.pinDesktopSizeKey)
        if !pinDesktopSize, wantsResize, cols > 0, rows > 0,
           ghostty?.beginRemoteSize(paneID: paneID, cols: cols, rows: rows) == true {
            client.ownsSize = true
        } else {
            client.watchesOnly = ghostty?.beginRemoteView(paneID: paneID) == true
        }
        if let owner = ghostty?.remoteOwners[paneID] {
            let takeover = RemoteTakeover(
                paneTitle: paneTitle(for: paneID),
                spaceName: spaceName(forPaneID: paneID),
                cols: owner.cols,
                rows: owner.rows,
                pinned: owner.pinned,
                state: .attached,
                date: Date()
            )
            client.takeover = takeover
            takeovers.record(takeover)
        }

        send(["ok": true, "proto": Self.protocolVersion], to: client)
        sendMeta(for: paneID, to: client)
        pushSnapshot(for: paneID, to: client, force: true)

        // The pty reflows a moment after the resize; without this second frame a
        // client can be left looking at the pre-resize (possibly blank) screen
        // until a program happens to emit output.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak client] in
            guard let self, let client, client.paneID == paneID else { return }
            self.pushSnapshot(for: paneID, to: client, force: true)
        }
        _ = surface
    }

    private func detach(_ client: Client) {
        leavePane(client)
        client.paneID = nil
        client.ownsSize = false
        client.watchesOnly = false
        client.takeover = nil
        client.lastSnapshot = nil
        send(["ok": true], to: client)
    }

    /// Hand the pane back to the desktop and log that the client left.
    private func leavePane(_ client: Client) {
        guard let paneID = client.paneID else { return }
        if client.ownsSize || client.watchesOnly {
            ghostty?.endRemoteSize(paneID: paneID)
        }
        if let takeover = client.takeover {
            takeovers.record(takeover.left(at: Date()))
        }
    }

    // MARK: - Frames

    private func pump() {
        guard !clients.isEmpty else { return }
        for client in clients.values {
            guard let paneID = client.paneID else { continue }
            pushSnapshot(for: paneID, to: client, force: false)
        }
    }

    private func pushSnapshot(for paneID: UUID, to client: Client, force: Bool) {
        guard let ghostty, let snapshot = ghostty.remoteSnapshot(for: paneID) else { return }
        if !force, snapshot.vt == client.lastSnapshot { return }
        client.lastSnapshot = snapshot.vt
        client.seq += 1
        send([
            "t": "snapshot",
            "seq": client.seq,
            "cols": snapshot.cols,
            "rows": snapshot.rows,
            "vt": snapshot.vt
        ], to: client)
    }

    private func sendMeta(for paneID: UUID, to client: Client) {
        var meta: [String: Any] = ["t": "meta", "id": paneID.uuidString]
        if let workspace {
            if let title = workspace.paneTitles[paneID] { meta["title"] = title }
            if let pwd = workspace.panePwds[paneID] { meta["cwd"] = pwd }
            meta["tab"] = workspace.tabs.first(where: { $0.splitTree.allPaneIDs.contains(paneID) })?.title ?? ""
        }
        if let foreground = ghostty?.foregroundProcessName(for: paneID) {
            meta["foreground"] = foreground
            meta["status"] = "running"
        } else {
            meta["status"] = "idle"
        }
        send(meta, to: client)
    }

    // MARK: - Registry

    private func sessions() -> [[String: Any]] {
        guard let workspace, let ghostty else { return [] }
        var result: [[String: Any]] = []
        for (tabIndex, tab) in workspace.tabs.enumerated() {
            let projectName = spaceName(forTabID: tab.id)

            for paneID in tab.splitTree.allPaneIDs {
                guard let size = ghostty.remoteSurfaceSize(for: paneID) else { continue }
                var entry: [String: Any] = [
                    "id": paneID.uuidString,
                    "project": projectName,
                    "tab": tab.title,
                    "tabIndex": tabIndex,
                    "cols": size.cols,
                    "rows": size.rows,
                    "active": paneID == workspace.activeFocusedPaneID
                ]
                let title = workspace.paneTitles[paneID]
                if let title { entry["title"] = title }
                if let pwd = workspace.panePwds[paneID] { entry["cwd"] = pwd }
                let foreground = ghostty.foregroundProcessName(for: paneID)
                if let foreground { entry["foreground"] = foreground }
                if let agent = Self.agentName(title: title, foreground: foreground) {
                    entry["agent"] = agent
                }
                entry["status"] = foreground == nil ? "idle" : "running"
                // REQ-005: working / needsYou / done / idle, from terminal signals.
                if let agentStatus = agents?.panes[paneID] {
                    entry["agentState"] = agentStatus.state.rawValue
                    if let task = agentStatus.task { entry["agentTask"] = task }
                }
                result.append(entry)
            }
        }
        return result
    }

    /// Project the tab belongs to, named the way the sidebar groups it.
    private func spaceName(forTabID tabID: UUID) -> String {
        switch workspace?.namespace(forTabID: tabID) {
        case .project(let id):
            return projects?.projects.first(where: { $0.id == id })?.displayName ?? "Project"
        case .freeTerminal:
            return "Terminals"
        case nil:
            return "Sessions"
        }
    }

    private func spaceName(forPaneID paneID: UUID) -> String {
        guard let tab = workspace?.tabs.first(where: { $0.splitTree.allPaneIDs.contains(paneID) }) else {
            return "Sessions"
        }
        return spaceName(forTabID: tab.id)
    }

    private func paneTitle(for paneID: UUID) -> String {
        guard let workspace else { return "" }
        return workspace.paneTitles[paneID]
            ?? workspace.tabs.first(where: { $0.splitTree.allPaneIDs.contains(paneID) })?.title
            ?? ""
    }

    private func sessionSummary() -> [String: Any] {
        let list = sessions()
        let running = list.filter { ($0["status"] as? String) == "running" }.count
        return ["total": list.count, "running": running, "idle": list.count - running]
    }

    // MARK: - Input

    private func writeRaw(_ data: Data, to client: Client) {
        guard let paneID = client.paneID, let surface = ghostty?.surface(for: paneID) else { return }
        writeRaw(data, to: surface)
    }

    private func writeRaw(_ data: Data, to surface: ghostty_surface_t) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            _ = ghostty_surface_input_raw(surface, base, UInt(raw.count))
        }
    }

    private func paste(_ text: String, to client: Client) {
        guard let paneID = client.paneID, let surface = ghostty?.surface(for: paneID) else { return }
        ghostty?.pasteText(text, into: surface)
    }

    // MARK: - New session

    private func createSession(_ object: [String: Any], client: Client) {
        guard let workspace else { return }
        var configuration = TerminalSurfaceConfiguration()
        if let cwd = object["cwd"] as? String, !cwd.isEmpty {
            configuration.workingDirectory = cwd
        }
        if let command = object["command"] as? String, !command.isEmpty {
            configuration.command = command
        }
        let tabID = workspace.newTab(makeActive: true, configuration: configuration)
        guard let tab = workspace.tabs.first(where: { $0.id == tabID }),
              let paneID = tab.splitTree.allPaneIDs.first else {
            send(["ok": false, "error": "could not create session"], to: client)
            return
        }
        send(["ok": true, "id": paneID.uuidString], to: client)
    }

    // MARK: - Helpers

    /// Which coding agent a pane is running, inferred from its title. Agents all
    /// show up as `node`/`bun` in the foreground pid, which is useless in a list.
    static func agentName(title: String?, foreground: String?) -> String? {
        let candidates = [title ?? "", foreground ?? ""].joined(separator: " ").lowercased()
        let markers: [(String, String)] = [
            ("claude", "claude"),
            ("\u{3C0}", "pi"),
            (" pi ", "pi"),
            ("codex", "codex"),
            ("opencode", "opencode"),
            ("cursor", "cursor"),
            ("aider", "aider"),
            ("gemini", "gemini")
        ]
        for (marker, name) in markers where candidates.contains(marker) {
            return name
        }
        return nil
    }

    private static func uuid(_ value: Any?) -> UUID? {
        guard let string = value as? String else { return nil }
        return UUID(uuidString: string)
    }
}

/// One attach or detach, for Settings › Remote access › Recent takeovers.
struct RemoteTakeover: Identifiable, Equatable {
    enum State {
        case attached
        case left
    }

    let id = UUID()
    let paneTitle: String
    let spaceName: String
    let cols: Int
    let rows: Int
    /// The desktop kept its size; `cols`×`rows` is the desktop pane.
    let pinned: Bool
    let state: State
    let date: Date

    /// The matching "left" entry; a new row with its own id.
    func left(at date: Date) -> RemoteTakeover {
        RemoteTakeover(
            paneTitle: paneTitle,
            spaceName: spaceName,
            cols: cols,
            rows: rows,
            pinned: pinned,
            state: .left,
            date: date
        )
    }
}

/// Recent takeovers, newest first, in memory only. Owned by the app rather than
/// the control server so the Settings window can observe it before the server
/// starts.
@Observable
final class RemoteTakeoverLog {
    static let limit = 20

    private(set) var entries: [RemoteTakeover] = []

    func record(_ entry: RemoteTakeover) {
        entries.insert(entry, at: 0)
        if entries.count > Self.limit {
            entries.removeLast(entries.count - Self.limit)
        }
    }
}
