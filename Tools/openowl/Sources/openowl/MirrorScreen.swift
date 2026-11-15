import Foundation

/// The pane's screen rebuilt from one VT snapshot.
///
/// `ghostty_surface_format_vt` output is meant to be replayed into a blank
/// terminal: a soft-wrapped row comes out joined to the next one as a single
/// long line, gaps between words are stepped over with CUF, and blank cells at
/// the end of a row are not written at all. Painted over the previous frame
/// that leaves old text in every gap and, with autowrap off, piles the tail of
/// each long line onto the last column. So the attach client replays the
/// snapshot here, into a grid of the snapshot's own size, and paints rows from
/// the grid (`MirrorPainter`).
struct MirrorScreen {
    struct Cell: Equatable {
        /// The grapheme in this cell; empty for a blank cell and for the right
        /// half of a wide character.
        var text = ""
        /// 2 for a wide character, 0 for the cell its right half occupies.
        var width = 1
        /// SGR sequences in effect, counted from the last reset.
        var pen = ""
        /// The open OSC 8 sequence, or empty.
        var link = ""

        static let blank = Cell()
    }

    let cols: Int
    let rows: Int
    private(set) var grid: [[Cell]]
    private(set) var cursor = (row: 0, col: 0)
    /// Terminal state the snapshot carries besides cells: OSC 10/11 colors and
    /// kitty keyboard flags. Handed to the local terminal as is, so it draws in
    /// the pane's colors and encodes keys the way the pane's program expects.
    private(set) var state = ""

    private var pendingWrap = false
    private var pen = ""
    private var link = ""
    private var saved: (row: Int, col: Int, pendingWrap: Bool, pen: String)?

    init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
        grid = Array(repeating: Array(repeating: .blank, count: cols), count: rows)
    }

    /// Whether any cell shows something other than a space.
    var hasText: Bool {
        grid.contains { row in row.contains { !$0.text.isEmpty && $0.text != " " } }
    }

    mutating func feed(_ vt: String) {
        let scalars = Array(vt.unicodeScalars)
        var text = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let value = scalars[index].value
            let isControl = value < 0x20 || (0x7F...0x9F).contains(value)
            if isControl, !text.isEmpty {
                put(String(text))
                text = String.UnicodeScalarView()
            }
            switch value {
            case 0x1B:
                index = escape(scalars, at: index)
                continue
            case 0x0D:
                cursor.col = 0
                pendingWrap = false
            case 0x0A:
                lineFeed()
            default:
                // Other controls (SO/SI for charsets, BEL) don't touch cells.
                if !isControl { text.append(scalars[index]) }
            }
            index += 1
        }
        if !text.isEmpty { put(String(text)) }
    }

    // MARK: - Printing

    private mutating func put(_ text: String) {
        for character in text {
            let width = Render.cellWidth(character)
            if width == 0 {
                appendToPrevious(character)
                continue
            }
            if pendingWrap { wrap() }
            // A wide character that doesn't fit leaves the last column empty and
            // goes to the next row, as in the terminal it came from.
            if cursor.col + width > cols { wrap() }
            grid[cursor.row][cursor.col] = Cell(text: String(character), width: width, pen: pen, link: link)
            if width == 2 {
                grid[cursor.row][cursor.col + 1] = Cell(text: "", width: 0, pen: pen, link: link)
            }
            cursor.col += width
            if cursor.col >= cols {
                cursor.col = cols - 1
                pendingWrap = true
            }
        }
    }

    /// Combining marks and the like join the grapheme before them.
    private mutating func appendToPrevious(_ character: Character) {
        var col = pendingWrap ? cursor.col : cursor.col - 1
        if col > 0, grid[cursor.row][col].width == 0 { col -= 1 }
        guard col >= 0 else { return }
        grid[cursor.row][col].text.append(character)
    }

    private mutating func wrap() {
        cursor.col = 0
        pendingWrap = false
        lineFeed()
    }

    private mutating func lineFeed() {
        pendingWrap = false
        if cursor.row == rows - 1 {
            grid.removeFirst()
            grid.append(Array(repeating: .blank, count: cols))
        } else {
            cursor.row += 1
        }
    }

    // MARK: - Escape sequences

    /// Handles the sequence starting at `start` (an ESC) and returns the index
    /// just past it.
    private mutating func escape(_ scalars: [Unicode.Scalar], at start: Int) -> Int {
        guard start + 1 < scalars.count else { return scalars.count }
        switch scalars[start + 1] {
        case "[":
            var index = start + 2
            var params = ""
            while index < scalars.count, (0x20...0x3F).contains(scalars[index].value) {
                params.unicodeScalars.append(scalars[index])
                index += 1
            }
            guard index < scalars.count else { return scalars.count }
            let sequence = String(String.UnicodeScalarView(scalars[start...index]))
            csi(params: params, final: scalars[index], sequence: sequence)
            return index + 1
        case "]":
            var index = start + 2
            var body = ""
            while index < scalars.count {
                let value = scalars[index].value
                if value == 0x07 { index += 1; break }
                if value == 0x1B, index + 1 < scalars.count, scalars[index + 1] == "\\" { index += 2; break }
                body.unicodeScalars.append(scalars[index])
                index += 1
            }
            osc(body)
            return index
        case "7":
            saved = (cursor.row, cursor.col, pendingWrap, pen)
            return start + 2
        case "8":
            if let saved {
                cursor = (saved.row, saved.col)
                pendingWrap = saved.pendingWrap
                pen = saved.pen
            }
            return start + 2
        default:
            // Charset designations (ESC ( 0 ...) and invocations: the cells
            // already hold the translated characters.
            var index = start + 1
            while index < scalars.count, (0x20...0x2F).contains(scalars[index].value) { index += 1 }
            return min(index + 1, scalars.count)
        }
    }

    private mutating func csi(params: String, final: Unicode.Scalar, sequence: String) {
        let numbers = params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let first = max(1, numbers.first ?? 1)
        switch final {
        case "m" where !params.hasPrefix(">") && !params.hasPrefix("<"):
            if params.isEmpty || params == "0" {
                pen = ""
            } else if params.hasPrefix("0;") {
                pen = sequence
            } else {
                pen += sequence
            }
        case "H", "f":
            let row = numbers.count > 0 ? max(1, numbers[0]) : 1
            let col = numbers.count > 1 ? max(1, numbers[1]) : 1
            cursor = (min(row, rows) - 1, min(col, cols) - 1)
            pendingWrap = false
        case "C":
            cursor.col = min(cursor.col + first, cols - 1)
            pendingWrap = false
        case "X":
            for col in cursor.col..<min(cursor.col + first, cols) {
                grid[cursor.row][col] = .blank
            }
        case "u" where params.hasPrefix("="):
            state += sequence
        default:
            break
        }
    }

    private mutating func osc(_ body: String) {
        let sequence = "\u{1B}]" + body + "\u{1B}\\"
        guard body.hasPrefix("8;") else {
            state += sequence
            return
        }
        // OSC 8 ; params ; uri — an empty uri closes the link.
        let uri = body.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false).dropFirst(2).first ?? ""
        link = uri.isEmpty ? "" : sequence
    }
}

/// Paints `MirrorScreen`s onto the local terminal. Every row it writes is fully
/// defined — positioned, reset to the default pen, erased, repainted — so
/// nothing from an earlier frame can survive in it; rows identical to what is
/// already on screen are skipped, which keeps a spinner tick to a few bytes.
struct MirrorPainter {
    private var painted: [String?] = []
    private var paintedSize = (cols: 0, rows: 0)
    private var paintedState = ""

    /// Forget what row `row` shows (something else drew over it).
    mutating func invalidate(row: Int) {
        if row < painted.count { painted[row] = nil }
    }

    mutating func frame(for screen: MirrorScreen, viewport: (cols: Int, rows: Int)) -> String {
        if paintedSize != viewport {
            painted = Array(repeating: nil, count: viewport.rows)
            paintedSize = viewport
        }

        var out = ""
        if screen.state != paintedState {
            out += screen.state
            paintedState = screen.state
        }

        // A screen taller than ours is a pre-resize frame: keep its bottom rows,
        // where the prompt is.
        let top = max(0, screen.rows - viewport.rows)
        for row in 0..<viewport.rows {
            let source = top + row
            let line = source < screen.rows ? Self.line(screen.grid[source], width: viewport.cols) : ""
            if painted[row] == line { continue }
            out += "\u{1B}[\(row + 1);1H\u{1B}[0m\u{1B}[2K" + line
            painted[row] = line
        }

        let cursorRow = screen.cursor.row - top
        if cursorRow >= 0 {
            out += "\u{1B}[\(cursorRow + 1);\(min(screen.cursor.col, viewport.cols - 1) + 1)H"
        }
        return out
    }

    /// One row's cells as text plus SGR/OSC 8, cut at `width` columns. Trailing
    /// blanks are left out: the row was just erased.
    static func line(_ cells: [MirrorScreen.Cell], width: Int) -> String {
        let closeLink = "\u{1B}]8;;\u{1B}\\"
        let end = (cells.lastIndex { $0 != .blank } ?? -1) + 1
        var out = ""
        var pen = ""
        var link = ""
        var used = 0
        for cell in cells[0..<end] where cell.width > 0 {
            if used + cell.width > width { break }
            if cell.pen != pen {
                out += "\u{1B}[0m" + cell.pen
                pen = cell.pen
            }
            if cell.link != link {
                out += cell.link.isEmpty ? closeLink : cell.link
                link = cell.link
            }
            out += cell.text.isEmpty ? " " : cell.text
            used += cell.width
        }
        if !pen.isEmpty { out += "\u{1B}[0m" }
        if !link.isEmpty { out += closeLink }
        return out
    }
}
