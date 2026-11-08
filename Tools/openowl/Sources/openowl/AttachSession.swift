import Darwin
import Foundation

/// Attach a pane: mirror its VT snapshots into this terminal and forward the
/// user's keystrokes back. Ctrl-A d detaches, leaving the session running;
/// Ctrl-A s detaches too and asks the caller for the session panel.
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
    /// Set by Ctrl-A s: the caller should show the panel instead of exiting.
    private(set) var switchRequested = false
    private var receivedFirstFrame = false
    private var syncedCount = 0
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
            Console.write("已离开会话（它还在后台运行；openowl panel 里选中它回车即可回到这里）\n")
        }

        client.setNonBlocking()

        if client.readMessage()?.isEmpty == false {
            // attach reply consumed
        }

        // Make the takeover discoverable: title carries the detach key, and a
        // short toast says what just happened.
        Console.write("\u{1B}]0;openOwl 接管中 · Ctrl-A s 切换会话 · Ctrl-A d 离开\u{7}")
        showToast("已接管 · Ctrl-A s 切换会话 · Ctrl-A d 离开（Ctrl-A ? 帮助）")
        _ = client.send(["op": "sync"])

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

            // If nothing usable has arrived yet (idle pane right after attach),
            // poke the server a few times instead of staring at a blank screen.
            if !receivedFirstFrame, syncedCount < 8 {
                syncedCount += 1
                _ = client.send(["op": "sync"])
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
            // Pre-resize frames describe the old, taller screen. Keep the bottom
            // rows: the top of an idle shell is blank history, the prompt is at
            // the bottom.
            lines = Array(lines.suffix(viewport.rows))
            payload = lines.joined(separator: "\n")
        }
        // Only treat a frame as "usable" once it has real text in it.
        let visible = payload
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .contains { !$0.isEmpty }
        if !visible, !receivedFirstFrame { return }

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
                case UInt8(ascii: "d"), UInt8(ascii: "q"):
                    detachRequested = true
                    return
                case UInt8(ascii: "s"):
                    switchRequested = true
                    detachRequested = true
                    return
                case UInt8(ascii: "?"):
                    showToast("Ctrl-A s 切换会话 · Ctrl-A d / Ctrl-A q 离开 · Ctrl-A Ctrl-A 发送字面 Ctrl-A")
                    continue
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

    /// Transient banner drawn over the first row; the next full frame clears it.
    private func showToast(_ text: String) {
        Console.write(Console.cursorHome + "\u{1B}[7m " + text + " \u{1B}[0m")
    }

    private func installWindowSignal() {
        signal(SIGWINCH) { _ in
            AttachSession.windowChanged = true
        }
    }
}
