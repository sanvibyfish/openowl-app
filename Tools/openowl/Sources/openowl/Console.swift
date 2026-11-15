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
    /// Draw without autowrap: a single off-by-one cell must never make the whole
    /// frame wrap and scroll.
    static var disableAutowrap: String { esc + "[?7l" }
    static var enableAutowrap: String { esc + "[?7h" }

    /// Selected row: accent background that reads well in dark and light themes.
    static func selectionBar(_ text: String, width: Int) -> String {
        esc + "[48;5;238m" + esc + "[97m" + Render.pad(text, width) + esc + "[0m"
    }

    static func bold(_ text: String) -> String { esc + "[1m" + text + esc + "[0m" }
    static func dim(_ text: String) -> String { esc + "[2m" + text + esc + "[0m" }
    static func reverse(_ text: String) -> String { esc + "[7m" + text + esc + "[0m" }
    static func color(_ code: Int, _ text: String) -> String { "\(esc)[\(code)m\(text)\(esc)[0m" }

    static var isTTY: Bool { isatty(STDIN_FILENO) == 1 }

    static func size() -> Size {
        // Ask every fd we own: under SSH/remote-terminal setups stdout can be a
        // pipe while stdin is the real tty (and vice versa). Falling back to a
        // fake 80x24 makes the panel wider than the terminal, which wraps every
        // line and scrolls the screen instead of drawing in place.
        for fd in [STDOUT_FILENO, STDIN_FILENO, STDERR_FILENO] {
            var window = winsize()
            if ioctl(fd, TIOCGWINSZ, &window) == 0, window.ws_col > 0, window.ws_row > 0 {
                return Size(cols: Int(window.ws_col), rows: Int(window.ws_row))
            }
        }

        let env = ProcessInfo.processInfo.environment
        if let cols = Int(env["COLUMNS"] ?? ""), let rows = Int(env["LINES"] ?? ""),
           cols > 0, rows > 0 {
            return Size(cols: cols, rows: rows)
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
        let current = displayWidth(value)
        if current == width { return value }
        if current > width {
            // Truncate on visible columns, not characters: CJK and emoji take two.
            var kept = ""
            var used = 0
            for character in plain(value) {
                let w = displayWidth(String(character))
                if used + w > width - 1 { break }
                kept.append(character)
                used += w
            }
            return kept + String(repeating: " ", count: max(0, width - used - 1)) + "…"
        }
        return value + String(repeating: " ", count: width - current)
    }

    /// Strips SGR sequences for width math.
    static func plain(_ value: String) -> String {
        value.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*m",
            with: "",
            options: .regularExpression
        )
    }

    /// Drops trailing spaces without touching interior whitespace.
    static func trimmingTrailingSpaces(_ value: String) -> String {
        var text = value
        while text.hasSuffix(" ") { text.removeLast() }
        return text
    }

    /// Terminal cell width of a string (CJK/emoji are double width).
    static func displayWidth(_ value: String) -> Int {
        var width = 0
        for scalar in plain(value).unicodeScalars {
            width += scalarWidth(scalar)
        }
        return width
    }

    /// Cell width of one grapheme cluster, following Ghostty's rules: the first
    /// scalar decides, then VS16 makes an emoji wide and VS15 makes it narrow.
    /// The attach mirror wraps unwrapped snapshot lines with this, so it has to
    /// agree with the terminal that produced them.
    static func cellWidth(_ character: Character) -> Int {
        let scalars = character.unicodeScalars
        guard let first = scalars.first else { return 0 }
        var width = scalarWidth(first)
        for scalar in scalars.dropFirst() where first.properties.isEmoji {
            switch scalar.value {
            case 0xFE0F, 0x1F3FB...0x1F3FF: width = 2
            case 0xFE0E: width = 1
            default: break
            }
        }
        return width
    }

    private static func scalarWidth(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case 0x0300...0x036F, 0x200B...0x200F, 0xFE00...0xFE0F:
            return 0      // combining marks, zero-width, variation selectors
        case 0x1100...0x115F, 0x2329...0x232A, 0x2E80...0x303E, 0x3041...0x33FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
             0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF,
             0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1B000...0x1B2FF, 0x1F200...0x1F2FF,
             0x20000...0x3FFFD:
            return 2
        default:
            // Emoji presentation is what makes ✅ or 🚀 wide; text-presentation
            // symbols in the same blocks (🌡, ☀) stay narrow.
            return scalar.properties.isEmojiPresentation ? 2 : 1
        }
    }

    static func shortID(_ session: [String: Any]) -> String {
        String((session["id"] as? String ?? "").prefix(8))
    }
}
