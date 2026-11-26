import AppKit
import SpikeKit
import SwiftTerm

/// Minimal mirror client: a SwiftTerm TerminalView attached to one dev-app pane
/// over the control socket. Today the socket only streams VT snapshots, so each
/// frame is replayed over a cleared screen inside synchronized output; with a
/// pty byte tap the same view would get the snapshot once and then raw bytes.
///
///   mirror-view <pane-prefix> [cols rows] [--shot out.png] [--seconds N] [--type text] [--probe-queries]

/// Drops the replies SwiftTerm generates for terminal queries (DA, DSR, kitty
/// `CSI ? u`, XTVERSION...). The Mac's Ghostty already answers them on the pty;
/// forwarding ours too would type the answer into the program.
final class MirrorTerminalView: TerminalView {
    var droppedResponses: [String] = []
    override nonisolated func send(source: Terminal, data: ArraySlice<UInt8>) {
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\u{1B}", with: "\\e")
        DispatchQueue.main.async { self.droppedResponses.append(text) }
    }
}

final class Mirror: NSObject, TerminalViewDelegate, NSApplicationDelegate {
    let args: [String]
    var window: NSWindow!
    var view: MirrorTerminalView!
    let socket = try! DevSocket()
    var paneID = ""
    var frames = 0
    var sentInput: [String] = []

    init(args: [String]) { self.args = args }

    func option(_ name: String) -> String? {
        args.firstIndex(of: name).map { args[$0 + 1] }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let positional = args.filter { !$0.hasPrefix("--") && !(option("--shot") == $0 || option("--seconds") == $0 || option("--type") == $0) }
        let cols = positional.count > 2 ? Int(positional[1])! : 80
        let rows = positional.count > 2 ? Int(positional[2])! : 24

        _ = socket.request(["op": "hello"])
        let listReply = socket.request(["op": "list"])
        let sessions = listReply?["sessions"] as? [[String: Any]] ?? []
        if sessions.isEmpty { print("list reply: \(String(describing: listReply))") }
        guard let pane = sessions.first(where: { ($0["id"] as? String ?? "").lowercased().hasPrefix(positional[0].lowercased()) }) else {
            fatalError("no pane \(positional) in \(sessions.count) sessions")
        }
        paneID = pane["id"] as! String

        view = MirrorTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  font: NSFont(name: "Menlo", size: 13))
        view.terminalDelegate = self
        view.resize(cols: cols, rows: rows)
        let size = view.getOptimalFrameSize().size
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "SwiftTerm mirror · \(pane["title"] as? String ?? paneID.prefix(8).description)"
        window.contentView = view
        window.center()
        window.orderFrontRegardless()

        let dims = view.terminalDimensions
        socket.send(["op": "attach", "id": paneID, "cols": dims.cols, "rows": dims.rows, "resize": true])
        Thread.detachNewThread { [weak self] in self?.readLoop() }

        if args.contains("--probe-queries") {
            // DA1 + DSR 6: SwiftTerm must answer these, and the answers must not reach the pty.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.view.feed(text: "\u{1B}[c\u{1B}[6n") }
        }
        if let text = option("--type") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.view.send(txt: text) }
        }
        if let seconds = option("--seconds").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { self.finish() }
        }
    }

    func readLoop() {
        while true {
            guard let message = socket.read(timeout: 3600) else { return }
            guard message["t"] as? String == "snapshot", let vt = message["vt"] as? String else { continue }
            DispatchQueue.main.async {
                self.frames += 1
                // One snapshot = one whole screen: clear, replay, all inside DEC 2026
                // so the renderer never shows the half-drawn frame.
                self.view.feed(text: "\u{1B}[?2026h\u{1B}[0m\u{1B}[H\u{1B}[2J" + vt + "\u{1B}[?2026l")
            }
        }
    }

    func finish() {
        if let path = option("--shot") {
            // Window capture keeps the layer-drawn default background that
            // cacheDisplay leaves out.
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try! capture.run()
            capture.waitUntilExit()
            print("screenshot \(path) (screencapture exit \(capture.terminationStatus))")
        }
        let dims = view.terminalDimensions
        print("frames \(frames), grid \(dims.cols)x\(dims.rows)")
        print("input forwarded: \(sentInput)")
        print("query replies dropped: \(view.droppedResponses)")
        socket.send(["op": "detach"])
        NSApp.terminate(nil)
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sentInput.append(String(decoding: data, as: UTF8.self))
        socket.send(["op": "input", "data": Data(data).base64EncodedString()])
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        socket.send(["op": "resize", "cols": newCols, "rows": newRows])
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let mirror = Mirror(args: Array(CommandLine.arguments.dropFirst()))
    app.delegate = mirror
    app.run()
}
