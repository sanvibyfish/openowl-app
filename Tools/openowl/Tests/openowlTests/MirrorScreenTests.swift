import Testing
@testable import openowl

private let esc = "\u{1B}"

private func screen(_ vt: String, cols: Int, rows: Int) -> MirrorScreen {
    var screen = MirrorScreen(cols: cols, rows: rows)
    screen.feed(vt)
    return screen
}

/// Row text with blanks as spaces and trailing blanks dropped.
private func text(_ screen: MirrorScreen, _ row: Int) -> String {
    var line = ""
    for cell in screen.grid[row] where cell.width > 0 {
        line += cell.text.isEmpty ? " " : cell.text
    }
    while line.hasSuffix(" ") { line.removeLast() }
    return line
}

@Suite("Attach mirror screen")
struct MirrorScreenTests {

    @Test func unwrappedLineIsSplitAtTheSnapshotWidth() {
        // format_vt joins soft-wrapped rows into one line.
        let s = screen("abcdefghij\r\nnext", cols: 4, rows: 5)
        #expect(text(s, 0) == "abcd")
        #expect(text(s, 1) == "efgh")
        #expect(text(s, 2) == "ij")
        #expect(text(s, 3) == "next")
    }

    @Test func wideCharacterThatDoesNotFitMovesToTheNextRow() {
        let s = screen("ab中文", cols: 5, rows: 2)
        #expect(text(s, 0) == "ab中")
        #expect(s.grid[0][4] == .blank)
        #expect(text(s, 1) == "文")
    }

    @Test func cursorForwardLeavesBlankCells() {
        let s = screen("a\(esc)[3Cb", cols: 10, rows: 1)
        #expect(text(s, 0) == "a   b")
        #expect(s.grid[0][1] == .blank)
    }

    @Test func trailingCursorPositionIsTheProgramsCursor() {
        let s = screen("hi\r\n\r\n\(esc)[2;5H\(esc)[0m", cols: 10, rows: 3)
        #expect(s.cursor == (row: 1, col: 4))
    }

    @Test func pendingWrapRestoreDoesNotAddText() {
        // How format_vt restores a cursor parked past the last column.
        let s = screen("abc\(esc)[1;3H \(esc)7\(esc)[X\(esc)8", cols: 3, rows: 2)
        #expect(text(s, 0) == "ab")
        #expect(text(s, 1) == "")
        #expect(s.cursor == (row: 0, col: 2))
    }

    @Test func penIsTrackedFromTheLastReset() {
        let s = screen("\(esc)[0m\(esc)[1m\(esc)[31mA\(esc)[0mB", cols: 4, rows: 1)
        #expect(s.grid[0][0].pen == "\(esc)[1m\(esc)[31m")
        #expect(s.grid[0][1].pen == "")
    }

    @Test func colorsAndKeyboardStateAreKeptOutOfTheCells() {
        let s = screen("\(esc)]11;rgb:1d/1f/21\(esc)\\x\(esc)[=1;1u", cols: 2, rows: 1)
        #expect(text(s, 0) == "x")
        #expect(s.state == "\(esc)]11;rgb:1d/1f/21\(esc)\\\(esc)[=1;1u")
    }

    @Test func charsetDesignationsAreNotText() {
        let s = screen("─\(esc)(0", cols: 2, rows: 1)
        #expect(text(s, 0) == "─")
    }

    @Test func blankFrameHasNoText() {
        #expect(!screen("\r\n\r\n", cols: 4, rows: 3).hasText)
        #expect(screen("\r\nx", cols: 4, rows: 3).hasText)
    }
}

@Suite("Attach mirror painter")
struct MirrorPainterTests {

    @Test func everyRowIsErasedInTheDefaultPenBeforeItIsPainted() {
        var painter = MirrorPainter()
        let frame = painter.frame(for: screen("\(esc)[44mab\r\ncd", cols: 4, rows: 3), viewport: (4, 3))
        #expect(frame.contains("\(esc)[1;1H\(esc)[0m\(esc)[2K\(esc)[0m\(esc)[44mab\(esc)[0m"))
        #expect(frame.contains("\(esc)[2;1H\(esc)[0m\(esc)[2K\(esc)[0m\(esc)[44mcd\(esc)[0m"))
        // A row with nothing in it is still erased.
        #expect(frame.contains("\(esc)[3;1H\(esc)[0m\(esc)[2K"))
    }

    @Test func shorterFrameLeavesNoRemnants() {
        var painter = MirrorPainter()
        _ = painter.frame(for: screen("a long line\r\nsecond", cols: 12, rows: 2), viewport: (12, 2))
        let next = painter.frame(for: screen("short\r\nsecond", cols: 12, rows: 2), viewport: (12, 2))
        // The changed row is erased whole; the unchanged one isn't resent.
        #expect(next.hasPrefix("\(esc)[1;1H\(esc)[0m\(esc)[2Kshort"))
        #expect(!next.contains("second"))
    }

    @Test func rowsAreCutAtTheViewportWidthByColumns() {
        // 3 columns: "a" fits, "中" (2) fits, "文" would straddle the edge.
        let cells = screen("a中文", cols: 6, rows: 1).grid[0]
        #expect(MirrorPainter.line(cells, width: 3) == "a中")
        #expect(MirrorPainter.line(cells, width: 4) == "a中")
        #expect(MirrorPainter.line(cells, width: 5) == "a中文")
    }

    @Test func tallerSnapshotKeepsItsBottomRowsAndMovesTheCursorWithThem() {
        var painter = MirrorPainter()
        let s = screen("r0\r\nr1\r\nr2\r\nr3\(esc)[4;3H", cols: 4, rows: 4)
        let frame = painter.frame(for: s, viewport: (4, 2))
        #expect(frame.contains("\(esc)[1;1H\(esc)[0m\(esc)[2Kr2"))
        #expect(frame.contains("\(esc)[2;1H\(esc)[0m\(esc)[2Kr3"))
        #expect(!frame.contains("r0"))
        #expect(frame.hasSuffix("\(esc)[2;3H"))
    }

    @Test func stateIsSentOnlyWhenItChanges() {
        var painter = MirrorPainter()
        let vt = "\(esc)]11;rgb:00/00/00\(esc)\\x"
        let first = painter.frame(for: screen(vt, cols: 2, rows: 1), viewport: (2, 1))
        let second = painter.frame(for: screen(vt + "y", cols: 2, rows: 1), viewport: (2, 1))
        #expect(first.hasPrefix("\(esc)]11;rgb:00/00/00\(esc)\\"))
        #expect(!second.contains("]11;"))
    }

    @Test func invalidatedRowIsRepainted() {
        var painter = MirrorPainter()
        let s = screen("same", cols: 4, rows: 1)
        _ = painter.frame(for: s, viewport: (4, 1))
        #expect(!painter.frame(for: s, viewport: (4, 1)).contains("same"))
        painter.invalidate(row: 0)
        #expect(painter.frame(for: s, viewport: (4, 1)).contains("same"))
    }

    @Test func viewportChangeRepaintsEverything() {
        var painter = MirrorPainter()
        let s = screen("x", cols: 4, rows: 1)
        _ = painter.frame(for: s, viewport: (4, 1))
        #expect(painter.frame(for: s, viewport: (3, 1)).contains("x"))
    }
}

@Suite("Cell width")
struct CellWidthTests {

    @Test func widths() {
        #expect(Render.cellWidth("a") == 1)
        #expect(Render.cellWidth("中") == 2)
        #expect(Render.cellWidth("，") == 2)
        #expect(Render.cellWidth("─") == 1)
        #expect(Render.cellWidth("🚀") == 2)
        #expect(Render.cellWidth("☀") == 1)
        #expect(Render.cellWidth("☀️") == 2)
        #expect(Render.cellWidth("👍🏽") == 2)
    }
}
