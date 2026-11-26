import Foundation
import SpikeKit

let args = Array(CommandLine.arguments.dropFirst())
let spikeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let outDir = spikeDir.appendingPathComponent("out")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func printDiffs(_ diffs: [GridDiff], limit: Int = 12) {
    for diff in diffs.prefix(limit) {
        print("  row \(diff.row) [\(diff.kind)] \(diff.detail)")
    }
    if diffs.count > limit { print("  … \(diffs.count - limit) more") }
}

// MARK: - width

/// Column width of every sample: libghostty-vt, SwiftTerm, and (when given) the
/// dev app's own answer measured with scripts/measure-widths.py.
func widthCommand(_ rest: [String]) {
    let samplesURL = spikeDir.appendingPathComponent("scripts/width-samples.json")
    let samples = try! JSONSerialization.jsonObject(with: Data(contentsOf: samplesURL)) as! [[String: String]]
    var dev: [String: Int] = [:]
    if let path = rest.first(where: { !$0.hasPrefix("--") }) {
        let measured = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [[String: Any]]
        for entry in measured { dev[entry["text"] as! String] = entry["width"] as? Int }
    }

    var mismatches = 0, devMismatches = 0
    print("group\tlabel\tghostty-vt\tswiftterm\tdev-app\tverdict")
    for sample in samples {
        let text = sample["text"]!
        let ghostty = GhosttyScreen(cols: 80, rows: 3)
        ghostty.feed(Array(("\u{1B}[H" + text).utf8))
        let swift = SwiftTermScreen(cols: 80, rows: 3)
        swift.feed(Array(("\u{1B}[H" + text).utf8))
        let gw = ghostty.cursor.x, sw = swift.grid().cursor.x
        // Same advance can still hide a different cell layout (cluster split).
        let layoutSame = ghostty.grid().text(row: 0) == swift.grid().text(row: 0)
        let dw = dev[text]
        var verdict = "ok"
        if gw != sw || !layoutSame { verdict = "MISMATCH"; mismatches += 1 }
        if let dw, dw != gw { verdict += " dev≠vt"; devMismatches += 1 }
        let devText = dw.map(String.init) ?? "-"
        if verdict != "ok" || rest.contains("--all") {
            print("\(sample["group"]!)\t\(sample["label"]!) [\(text)]\t\(gw)\t\(sw)\t\(devText)\t\(verdict)\(layoutSame ? "" : " (layout)")")
        }
    }
    print("\n\(samples.count) samples, \(mismatches) SwiftTerm≠Ghostty, \(devMismatches) dev-app≠libghostty-vt (dev measured: \(dev.count))")
}

// MARK: - seed

/// Replays one VT snapshot into a fresh Ghostty and a fresh SwiftTerm of the
/// snapshot's size and compares the two grids.
func replaySnapshot(_ vt: [UInt8], cols: Int, rows: Int, preview: [String]?) -> Bool {
    let ghostty = GhosttyScreen(cols: cols, rows: rows)
    ghostty.feed(vt)
    let swift = SwiftTermScreen(cols: cols, rows: rows)
    swift.feed(vt)
    let g = ghostty.grid(), s = swift.grid()
    let diffs = compare(g, s)
    print("  \(cols)x\(rows): \(vt.count) bytes, \(diffs.isEmpty ? "IDENTICAL (text+width+style+cursor)" : "\(diffs.count) diffs")")
    printDiffs(diffs)
    if let preview {
        // The app's plain-text read of the same pane, soft wraps joined: compare content only.
        let squash: (String) -> String = { $0.filter { !$0.isWhitespace } }
        let appText = squash(preview.joined())
        let replayText = squash(g.lines.joined())
        print("  app read_text vs ghostty replay content: \(replayText.hasSuffix(appText) || appText == replayText ? "same" : "DIFFERENT")")
        if !(replayText.hasSuffix(appText)) {
            print("    app:    \(appText.prefix(200))\n    replay: \(replayText.suffix(200))")
        }
    }
    if ProcessInfo.processInfo.environment["SPIKE_DUMP"] != nil {
        for (index, line) in s.lines.enumerated() { print(String(format: "  %2d|", index) + line) }
    }
    return diffs.isEmpty
}

func seedCommand(_ rest: [String]) {
    if rest.first == "--file" {
        guard rest.count >= 4, let cols = Int(rest[2]), let rows = Int(rest[3]) else { fail("seed --file <vt> <cols> <rows>") }
        let vt = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: rest[1])))
        _ = replaySnapshot(vt, cols: cols, rows: rows, preview: nil)
        return
    }
    guard rest.count >= 3, let cols = Int(rest[1]), let rows = Int(rest[2]) else { fail("seed <pane-id> <cols> <rows> [tag]") }
    let tag = rest.count > 3 ? rest[3] : "seed"
    let socket = try! DevSocket()
    _ = socket.request(["op": "hello"])
    let sessions = socket.request(["op": "list"])?["sessions"] as? [[String: Any]] ?? []
    guard let pane = sessions.first(where: { ($0["id"] as? String ?? "").lowercased().hasPrefix(rest[0].lowercased()) }),
          let paneID = pane["id"] as? String else { fail("no pane \(rest[0])") }

    socket.send(["op": "attach", "id": paneID, "cols": cols, "rows": rows, "resize": true])
    var latest: [String: Any]?
    let deadline = Date().addingTimeInterval(1.5)
    while let message = socket.read(timeout: deadline.timeIntervalSinceNow) {
        if message["t"] as? String == "snapshot",
           message["cols"] as? Int == cols, message["rows"] as? Int == rows {
            latest = message
        }
    }
    let preview = socket.request(["op": "preview", "id": paneID, "rows": rows])?["lines"] as? [String]
    socket.send(["op": "detach"])
    guard let latest, let vtString = latest["vt"] as? String else { fail("no \(cols)x\(rows) snapshot (got size?)") }
    let vt = Array(vtString.utf8)
    let file = outDir.appendingPathComponent("\(tag)-\(cols)x\(rows).vt")
    try! Data(vt).write(to: file)
    print("snapshot \(tag) saved \(file.path)")
    _ = replaySnapshot(vt, cols: cols, rows: rows, preview: preview)
}

// MARK: - stream

/// Raw pty bytes: (1) whole stream into both emulators, (2) for several cut
/// points, Ghostty runs the head, its snapshot seeds SwiftTerm, SwiftTerm gets
/// the tail; the result is compared with Ghostty running the whole stream.
func streamCommand(_ rest: [String]) {
    guard rest.count >= 3, let cols = Int(rest[1]), let rows = Int(rest[2]) else {
        fail("stream <bytes> <cols> <rows> [--cuts N] [--extras] [--any-cut] [--resize CxR]")
    }
    let bytes = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: rest[0])))
    // "--cuts all": every byte offset (ground-aligned ones dedupe to themselves).
    let cutsArg = rest.firstIndex(of: "--cuts").map { rest[$0 + 1] } ?? "24"
    let cuts = cutsArg == "all" ? bytes.count - 1 : Int(cutsArg)!
    let extras = rest.contains("--extras")
    let anyCut = rest.contains("--any-cut")

    let reference = GhosttyScreen(cols: cols, rows: rows)
    reference.feed(bytes)
    let expected = reference.grid()

    let whole = SwiftTermScreen(cols: cols, rows: rows)
    whole.feed(bytes)
    let wholeDiffs = compare(expected, whole.grid())
    print("\(URL(fileURLWithPath: rest[0]).lastPathComponent) \(cols)x\(rows) \(bytes.count) bytes")
    print("whole stream -> SwiftTerm vs Ghostty: \(wholeDiffs.isEmpty ? "IDENTICAL" : "\(wholeDiffs.count) diffs")")
    printDiffs(wholeDiffs)

    // Cut points: evenly spaced, moved forward to the next byte where Ghostty's
    // parser is at ground (what a termio tap must guarantee) unless --any-cut.
    var okSeed = 0, okSelf = 0, tried = 0
    var seen = Set<Int>()
    for index in 1...cuts {
        var cut = cutsArg == "all" ? index : bytes.count * index / (cuts + 1)
        let head = GhosttyScreen(cols: cols, rows: rows)
        head.feed(Array(bytes[..<cut]))
        if !anyCut {
            while cut < bytes.count && !head.atGround {
                head.feed([bytes[cut]])
                cut += 1
            }
        }
        if !seen.insert(cut).inserted || cut >= bytes.count { continue }
        let seed = head.snapshotVT(terminalExtras: extras)
        let tail = Array(bytes[cut...])

        let mirror = SwiftTermScreen(cols: cols, rows: rows)
        mirror.feed(seed)
        mirror.feed(tail)
        let diffs = compare(expected, mirror.grid())

        // Same experiment with Ghostty as the receiver isolates what the
        // snapshot itself loses from what SwiftTerm does differently.
        let selfMirror = GhosttyScreen(cols: cols, rows: rows)
        selfMirror.feed(seed)
        selfMirror.feed(tail)
        let selfDiffs = compare(expected, selfMirror.grid())

        tried += 1
        if diffs.isEmpty { okSeed += 1 }
        if selfDiffs.isEmpty { okSelf += 1 }
        if !diffs.isEmpty || !selfDiffs.isEmpty {
            print("cut @\(cut): seed+tail -> SwiftTerm \(diffs.count) diffs, -> Ghostty \(selfDiffs.count) diffs")
            printDiffs(diffs, limit: 4)
        }
    }
    print("seed+tail: SwiftTerm identical \(okSeed)/\(tried), Ghostty-as-receiver identical \(okSelf)/\(tried)\(extras ? " (terminal extras)" : "")\(anyCut ? " (arbitrary cuts)" : " (ground cuts)")")
}

// MARK: - bench

/// Parse throughput of the two headless emulators on one byte file, repeated.
func benchCommand(_ rest: [String]) {
    guard rest.count >= 3, let cols = Int(rest[1]), let rows = Int(rest[2]) else { fail("bench <bytes> <cols> <rows> [repeat]") }
    let chunk = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: rest[0])))
    let times = rest.count > 3 ? Int(rest[3])! : 200
    let total = Double(chunk.count * times) / 1_048_576
    let ghostty = GhosttyScreen(cols: cols, rows: rows)
    var start = Date()
    for _ in 0..<times { ghostty.feed(chunk) }
    let g = Date().timeIntervalSince(start)
    let swift = SwiftTermScreen(cols: cols, rows: rows)
    start = Date()
    for _ in 0..<times { swift.feed(chunk) }
    let s = Date().timeIntervalSince(start)
    print(String(format: "%.1f MB: libghostty-vt %.2fs (%.0f MB/s), SwiftTerm %.2fs (%.0f MB/s)", total, g, total / g, s, total / s))
}

switch args.first {
case "bench": benchCommand(Array(args.dropFirst()))
case "width": widthCommand(Array(args.dropFirst()))
case "seed": seedCommand(Array(args.dropFirst()))
case "stream": streamCommand(Array(args.dropFirst()))
default: fail("spike width|seed|stream …")
}
