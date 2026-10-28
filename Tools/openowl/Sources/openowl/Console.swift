import Darwin
import Foundation

/// Terminal plumbing shared by the attach loop and the manager UI: raw mode,
/// alternate screen, size queries and small ANSI helpers.
enum Console {
    struct Size {
        var cols: Int
        var rows: Int
    }

    static let esc = "\u{1B}"
    static var altScreenEnter: String { esc + "[?1049h" }
    static var altScreenExit: String { esc + "[?1049l" }
    static var clear: String { esc + "[H" + esc + "[2J" }
    static var cursorHome: String { esc + "[H" }
    static var showCursor: String { esc + "[?25h" }
    static var hideCursor: String { esc + "[?25l" }

    static func bold(_ text: String) -> String { esc + "[1m" + text + esc + "[0m" }
    static func dim(_ text: String) -> String { esc + "[2m" + text + esc + "[0m" }
    static func reverse(_ text: String) -> String { esc + "[7m" + text + esc + "[0m" }
    static func color(_ code: Int, _ text: String) -> String { "\(esc)[\(code)m\(text)\(esc)[0m" }

    static var isTTY: Bool { isatty(STDIN_FILENO) == 1 }

    static func size() -> Size {
        var window = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &window) == 0, window.ws_col > 0 {
            return Size(cols: Int(window.ws_col), rows: Int(window.ws_row))
        }
        return Size(cols: 80, rows: 24)
    }

    /// Put the terminal in raw mode (no echo, no line editing, no signal keys).
    static func enableRawMode() -> termios? {
        var original = termios()
        guard tcgetattr(STDIN_FILENO, &original) == 0 else { return nil }

        var raw = original
        cfmakeraw(&raw)
        // Keep output post-processing so "\n" still returns the carriage.
        raw.c_oflag |= tcflag_t(OPOST)
        guard tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == 0 else { return nil }
        return original
    }

    static func restore(_ state: termios?) {
        guard var state else { return }
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &state)
    }

    static func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    /// Blocks until a key is available; returns raw bytes.
    static func readBytes(max: Int = 1024) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: max)
        let count = read(STDIN_FILENO, &buffer, max)
        guard count > 0 else { return [] }
        return Array(buffer[0..<count])
    }
}

/// Human-friendly status/session table rendering.
enum Render {
    static func sessionsTable(_ sessions: [[String: Any]], highlight: Int? = nil) -> [String] {
        var lines: [String] = []
        let header = pad("STATUS", 8) + pad("TAB", 12) + pad("TITLE", 26) + "CWD / PROCESS"
        lines.append(Console.bold(header))
        for (index, session) in sessions.enumerated() {
            let status = session["status"] as? String ?? "?"
            let badge: String
            switch status {
            case "running": badge = Console.color(32, pad("running", 8))
            case "idle": badge = Console.dim(pad("idle", 8))
            default: badge = pad(status, 8)
            }
            let tab = pad(session["tab"] as? String ?? "-", 12)
            let title = pad(session["title"] as? String ?? shortID(session), 26)
            var tail = session["cwd"] as? String ?? ""
            if let foreground = session["foreground"] as? String, !foreground.isEmpty {
                tail += "  " + Console.color(36, foreground)
            }
            if session["active"] as? Bool == true {
                tail += "  " + Console.dim("(focused)")
            }
            let row = badge + tab + title + tail
            lines.append(highlight == index ? Console.reverse(row) : row)
        }
        return lines
    }

    static func pad(_ value: String, _ width: Int) -> String {
        let visible = plain(value)
        if visible.count == width { return value }
        if visible.count > width {
            // Truncate on the plain text, then re-apply the original colour so
            // long OSC titles cannot push the following columns out of line.
            return plain(String(visible.prefix(width - 1))) + "…"
        }
        return value + String(repeating: " ", count: width - visible.count)
    }

    /// Strips SGR sequences for width math.
    static func plain(_ value: String) -> String {
        value.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*m",
            with: "",
            options: .regularExpression
        )
    }

    static func shortID(_ session: [String: Any]) -> String {
        String((session["id"] as? String ?? "").prefix(8))
    }
}
