import Darwin
import Foundation

/// Attach a pane: mirror its VT snapshots into this terminal and forward the
/// user's keystrokes back. Ctrl-A d detaches, leaving the session running.
final class AttachSession {
    private let client: ControlClient
    private let paneID: String
    private let resizeOnAttach: Bool

    private var restoreState: termios?
    /// Viewport we asked the pty to take. Frames larger than this are the
    /// pre-resize snapshot and would paint outside the screen.
    private var viewport = (cols: 0, rows: 0)
    private var pendingPrefix = false
    private var detachRequested = false
    private var receivedFirstFrame = false
    private static var windowChanged = false

    init(client: ControlClient, paneID: String, resize: Bool) {
        self.client = client
        self.paneID = paneID
        self.resizeOnAttach = resize
    }

    func run() -> Int32 {
        let size = Console.size()
        viewport = (size.cols, size.rows)

        guard client.send([
            "op": "hello"
        ]) else { return 1 }
        _ = client.readMessage()

        guard client.send([
            "op": "attach",
            "id": paneID,
            "cols": size.cols,
            "rows": size.rows,
            "resize": resizeOnAttach
        ]) else { return 1 }

        restoreState = Console.enableRawMode()
        // No autowrap: if the remote viewport and this terminal ever disagree by
        // a cell, wrapping would scroll the screen instead of overwriting it.
        Console.write(Console.altScreenEnter + Console.clear + Console.hideCursor + Console.disableAutowrap)

        installWindowSignal()
        defer {
            Console.write(Console.enableAutowrap + Console.showCursor + Console.altScreenExit)
            Console.restore(restoreState)
            tcflush(STDIN_FILENO, TCIFLUSH)
            _ = client.send(["op": "detach"])
        }

        client.setNonBlocking()

        if client.readMessage()?.isEmpty == false {
            // attach reply consumed
        }

        while !detachRequested {
            if Self.windowChanged {
                Self.windowChanged = false
                let updated = Console.size()
                _ = client.send(["op": "resize", "cols": updated.cols, "rows": updated.rows])
            }

            var fds = [
                pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
                pollfd(fd: client.fd, events: Int16(POLLIN), revents: 0)
            ]
            let ready = poll(&fds, 2, 80)
            if ready < 0 {
                if errno == EINTR { continue }
                return 1
            }

            // Server frames first: rendering should not be delayed by input.
            if fds[1].revents & Int16(POLLIN) != 0 {
                for message in client.drainMessages() {
                    handle(message)
                }
            }

            if fds[0].revents & Int16(POLLIN) != 0 {
                let bytes = Console.readBytes()
                if bytes.isEmpty { break }
                handleInput(bytes)
            }
        }
        return 0
    }

    private func handle(_ message: [String: Any]) {
        switch message["t"] as? String {
        case "snapshot":
            renderSnapshot(message["vt"] as? String ?? "")
        case "meta":
            // Reserved for a status line; kept quiet so the terminal stays clean.
            break
        case "exit":
            detachRequested = true
        default:
            break
        }
    }

    private func renderSnapshot(_ vt: String) {
        // Clamp to the viewport: if the pty hasn't taken our size yet its frames
        // describe a larger screen, and painting those spills outside the window
        // (with autowrap off it truncates, but a stale frame still looks garbled).
        var payload = vt
        var lines = payload.components(separatedBy: "\n")
        if lines.count > viewport.rows {
            lines = Array(lines.prefix(viewport.rows))
            payload = lines.joined(separator: "\n")
        }

        // The snapshot covers every row (trailing blanks included), so only the
        // first frame needs a full clear; later frames overwrite in place.
        var frame = receivedFirstFrame ? Console.cursorHome : Console.clear
        receivedFirstFrame = true
        frame += payload
        Console.write(frame)
    }

    private func handleInput(_ bytes: [UInt8]) {
        var payload: [UInt8] = []
        for byte in bytes {
            if pendingPrefix {
                pendingPrefix = false
                switch byte {
                case UInt8(ascii: "d"):
                    detachRequested = true
                    return
                case 0x01:
                    payload.append(0x01)
                default:
                    payload.append(0x01)
                    payload.append(byte)
                }
                continue
            }
            if byte == 0x01 {
                pendingPrefix = true
                continue
            }
            payload.append(byte)
        }

        guard !payload.isEmpty else { return }
        _ = client.send([
            "op": "input",
            "data": Data(payload).base64EncodedString()
        ])
    }

    private func installWindowSignal() {
        signal(SIGWINCH) { _ in
            AttachSession.windowChanged = true
        }
    }
}
