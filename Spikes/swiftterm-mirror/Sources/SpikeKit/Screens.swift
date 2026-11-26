import Foundation
import GhosttyVt
import SwiftTerm

/// One terminal screen read back cell by cell, emulator independent, so a
/// Ghostty grid and a SwiftTerm grid can be compared column for column.
public struct Grid {
    public struct Cell: Equatable {
        /// Grapheme in the cell; "" for blank and for the right half of a wide char.
        public var text = ""
        /// 1 narrow, 2 wide (leading half), 0 right half of a wide char.
        public var width = 1
        /// Normalized style: "fg/bg/flags".
        public var style = ""
    }

    public var cols: Int
    public var rows: Int
    public var cells: [[Cell]]
    public var cursor: (x: Int, y: Int)

    /// Row as it looks: blanks as spaces, wide right halves dropped.
    public func text(row: Int) -> String {
        var line = ""
        for cell in cells[row] where cell.width != 0 {
            line += cell.text.isEmpty ? " " : cell.text
        }
        while line.hasSuffix(" ") { line.removeLast() }
        return line
    }

    public var lines: [String] { (0..<rows).map(text(row:)) }
}

public struct GridDiff {
    public var row: Int
    public var kind: String
    public var detail: String
}

/// Cell-wise comparison. `styles` off compares text/width only.
public func compare(_ a: Grid, _ b: Grid, styles: Bool = true) -> [GridDiff] {
    var diffs: [GridDiff] = []
    for row in 0..<min(a.rows, b.rows) {
        let ta = a.text(row: row), tb = b.text(row: row)
        if ta != tb {
            diffs.append(GridDiff(row: row, kind: "text", detail: "\n    ghostty |\(ta)|\n    swiftterm|\(tb)|"))
            continue
        }
        for col in 0..<min(a.cols, b.cols) {
            let ca = a.cells[row][col], cb = b.cells[row][col]
            if ca.width != cb.width {
                diffs.append(GridDiff(row: row, kind: "width", detail: "col \(col) '\(ca.text)' ghostty=\(ca.width) swiftterm=\(cb.width)"))
                break
            }
            // Style only matters where it shows: text, a painted background, or inverse.
            let parts = ca.style.split(separator: "/", omittingEmptySubsequences: false)
            let visible = !ca.text.isEmpty || parts[1] != "-" || parts[2].contains("r")
            if styles, visible, ca.style != cb.style {
                diffs.append(GridDiff(row: row, kind: "style", detail: "col \(col) '\(ca.text)' ghostty=\(ca.style) swiftterm=\(cb.style)"))
                break
            }
        }
    }
    if a.cursor.x != b.cursor.x || a.cursor.y != b.cursor.y {
        diffs.append(GridDiff(row: -1, kind: "cursor", detail: "ghostty=\(a.cursor) swiftterm=\(b.cursor)"))
    }
    return diffs
}

// MARK: - Ghostty (libghostty-vt, the fork's terminal core)

public final class GhosttyScreen {
    public let terminal: GhosttyTerminal
    public private(set) var cols: Int
    public private(set) var rows: Int

    public init(cols: Int, rows: Int, scrollback: Bool = true) {
        var handle: GhosttyTerminal?
        let result = ghostty_terminal_new(nil, &handle, UInt16(cols), UInt16(rows))
        precondition(result == GHOSTTY_SUCCESS && handle != nil, "ghostty_terminal_new failed \(result)")
        terminal = handle!
        self.cols = cols
        self.rows = rows
        // The app runs with grapheme-width-method = unicode, i.e. mode 2027 on.
        if ProcessInfo.processInfo.environment["SPIKE_NO_2027"] == nil {
            feed(Array("\u{1B}[?2027h".utf8))
        }
    }

    deinit { ghostty_terminal_free(terminal) }

    public func feed(_ bytes: [UInt8]) {
        bytes.withUnsafeBufferPointer { ghostty_terminal_vt_write(terminal, $0.baseAddress, $0.count) }
    }

    public func resize(cols: Int, rows: Int) {
        _ = ghostty_terminal_resize(terminal, UInt16(cols), UInt16(rows), 8, 16)
        self.cols = cols
        self.rows = rows
    }

    public var cursor: (x: Int, y: Int) {
        var x: UInt16 = 0, y: UInt16 = 0
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x)
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return (Int(x), Int(y))
    }

    /// Parser is between sequences (not inside UTF-8/ESC/CSI/OSC).
    public var atGround: Bool {
        var ground = false
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_VT_GROUND, &ground)
        return ground
    }

    private func ref(x: Int, y: Int) -> GhosttyGridRef? {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_ACTIVE
        point.value.coordinate = GhosttyPointCoordinate(x: UInt16(x), y: UInt32(y))
        var ref = GhosttyGridRef()
        ref.size = MemoryLayout<GhosttyGridRef>.size
        guard ghostty_terminal_grid_ref(terminal, point, &ref) == GHOSTTY_SUCCESS else { return nil }
        return ref
    }

    public func grid() -> Grid {
        var cells: [[Grid.Cell]] = []
        for y in 0..<rows {
            var line: [Grid.Cell] = []
            for x in 0..<cols {
                guard var ref = ref(x: x, y: y) else { line.append(Grid.Cell()); continue }
                var cell: GhosttyCell = 0
                _ = ghostty_grid_ref_cell(&ref, &cell)
                var wide = GHOSTTY_CELL_WIDE_NARROW
                _ = ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &wide)
                var buf = [UInt32](repeating: 0, count: 32)
                var count = 0
                _ = ghostty_grid_ref_graphemes(&ref, &buf, buf.count, &count)
                var text = ""
                for value in buf.prefix(count) {
                    if let scalar = Unicode.Scalar(value) { text.unicodeScalars.append(scalar) }
                }
                var style = GhosttyStyle()
                style.size = MemoryLayout<GhosttyStyle>.size
                _ = ghostty_grid_ref_style(&ref, &style)
                let width: Int
                switch wide {
                case GHOSTTY_CELL_WIDE_WIDE: width = 2
                case GHOSTTY_CELL_WIDE_SPACER_TAIL: width = 0
                default: width = 1   // narrow, or the empty spacer head before a wrapped wide char
                }
                line.append(Grid.Cell(text: width == 0 ? "" : text, width: width, style: Self.styleKey(style)))
            }
            cells.append(line)
        }
        return Grid(cols: cols, rows: rows, cells: cells, cursor: cursor)
    }

    static func colorKey(_ color: GhosttyStyleColor) -> String {
        switch color.tag {
        case GHOSTTY_STYLE_COLOR_PALETTE: return "p\(color.value.palette)"
        case GHOSTTY_STYLE_COLOR_RGB:
            let c = color.value.rgb
            return String(format: "#%02x%02x%02x", c.r, c.g, c.b)
        default: return "-"
        }
    }

    static func styleKey(_ s: GhosttyStyle) -> String {
        var flags = ""
        if s.bold { flags += "b" }
        if s.italic { flags += "i" }
        if s.underline != 0 { flags += "u" }
        if s.inverse { flags += "r" }
        if s.faint { flags += "d" }
        if s.strikethrough { flags += "s" }
        return "\(colorKey(s.fg_color))/\(colorKey(s.bg_color))/\(flags)"
    }

    /// The active area formatted the way the app's `ghostty_surface_format_vt`
    /// does (VT, unwrap, no trim, screen extras). `terminalExtras` additionally
    /// emits modes / scrolling region / tabstops / keyboard modes, which the
    /// app's ScreenFormatter path leaves out.
    public func snapshotVT(terminalExtras: Bool = false) -> [UInt8] {
        guard let start = ref(x: 0, y: 0), let end = ref(x: cols - 1, y: rows - 1) else { return [] }
        var selection = GhosttySelection()
        selection.size = MemoryLayout<GhosttySelection>.size
        selection.start = start
        selection.end = end
        selection.rectangle = false

        var screenExtra = GhosttyFormatterScreenExtra()
        screenExtra.size = MemoryLayout<GhosttyFormatterScreenExtra>.size
        screenExtra.cursor = true
        screenExtra.style = true
        screenExtra.hyperlink = true
        screenExtra.kitty_keyboard = true
        screenExtra.charsets = true
        var extra = GhosttyFormatterTerminalExtra()
        extra.size = MemoryLayout<GhosttyFormatterTerminalExtra>.size
        extra.screen = screenExtra
        if terminalExtras {
            extra.modes = true
            extra.scrolling_region = true
            extra.tabstops = true
            extra.keyboard = true
        }

        return withUnsafePointer(to: &selection) { selPointer -> [UInt8] in
            var options = GhosttyFormatterTerminalOptions()
            options.size = MemoryLayout<GhosttyFormatterTerminalOptions>.size
            options.emit = GHOSTTY_FORMATTER_FORMAT_VT
            options.unwrap = true
            options.trim = false
            options.extra = extra
            options.selection = selPointer
            var formatter: GhosttyFormatter?
            guard ghostty_formatter_terminal_new(nil, &formatter, terminal, options) == GHOSTTY_SUCCESS,
                  let formatter else { return [] }
            defer { ghostty_formatter_free(formatter) }
            var buffer = [UInt8](repeating: 0, count: 8 << 20)
            var written = 0
            let result = ghostty_formatter_format_buf(formatter, &buffer, buffer.count, &written)
            precondition(result == GHOSTTY_SUCCESS, "format failed \(result)")
            return Array(buffer.prefix(written))
        }
    }
}

// MARK: - SwiftTerm (headless Terminal)

public final class SwiftTermScreen: TerminalDelegate {
    public private(set) var terminal: Terminal!

    public init(cols: Int, rows: Int) {
        terminal = Terminal(delegate: self, options: TerminalOptions(cols: cols, rows: rows, scrollback: 1000))
    }

    public func send(source: Terminal, data: ArraySlice<UInt8>) {}

    public func feed(_ bytes: [UInt8]) { terminal.feed(byteArray: bytes) }

    public func resize(cols: Int, rows: Int) { terminal.resize(cols: cols, rows: rows) }

    public func grid() -> Grid {
        let cols = terminal.cols, rows = terminal.rows
        var cells: [[Grid.Cell]] = []
        for y in 0..<rows {
            var line: [Grid.Cell] = []
            var tail = false
            for x in 0..<cols {
                guard let data = terminal.getCharData(col: x, row: y) else { line.append(Grid.Cell()); continue }
                if tail {
                    tail = false
                    line.append(Grid.Cell(text: "", width: 0, style: Self.styleKey(data.attribute)))
                    continue
                }
                var text = terminal.getText(col: x, row: y) ?? ""
                if text == "\u{0}" { text = "" }
                let width = Int(data.width) >= 2 ? 2 : 1
                if width == 2 { tail = true }
                line.append(Grid.Cell(text: text, width: width, style: Self.styleKey(data.attribute)))
            }
            cells.append(line)
        }
        let c = terminal.getCursorLocation()
        return Grid(cols: cols, rows: rows, cells: cells, cursor: (c.x, c.y))
    }

    static func colorKey(_ color: Attribute.Color) -> String {
        switch color {
        case .ansi256(let code): return "p\(code)"
        case .trueColor(let r, let g, let b): return String(format: "#%02x%02x%02x", r, g, b)
        case .defaultColor, .defaultInvertedColor: return "-"
        }
    }

    static func styleKey(_ a: Attribute) -> String {
        var flags = ""
        if a.style.contains(.bold) { flags += "b" }
        if a.style.contains(.italic) { flags += "i" }
        if a.style.contains(.underline) { flags += "u" }
        if a.style.contains(.inverse) { flags += "r" }
        if a.style.contains(.dim) { flags += "d" }
        if a.style.contains(.crossedOut) { flags += "s" }
        return "\(colorKey(a.fg))/\(colorKey(a.bg))/\(flags)"
    }
}
