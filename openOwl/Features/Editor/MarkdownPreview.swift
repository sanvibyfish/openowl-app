import AppKit
import SwiftUI

// MARK: - Blocks

/// One block of a rendered Markdown document (REQ-011 T7). Built from the
/// system parser — `AttributedString(markdown:)` with `.full` syntax — by
/// walking its `presentationIntent` runs; inline text keeps the parser's
/// attributes (emphasis, inline code, links, image URLs) for the renderer.
indirect enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: AttributedString)
    case paragraph(AttributedString)
    /// A paragraph that holds nothing but images: shown as a placeholder
    /// line with the alt text. Nothing is loaded from disk or the network.
    case image(alt: String)
    case codeBlock(language: String?, code: String)
    case blockQuote([MarkdownBlock])
    case list(ordered: Bool, items: [MarkdownListItem])
    case table(MarkdownTable)
    case thematicBreak
}

struct MarkdownListItem: Equatable, Sendable {
    /// The number an ordered list shows (the source's own numbering).
    let ordinal: Int
    let blocks: [MarkdownBlock]
}

struct MarkdownTable: Equatable, Sendable {
    let alignments: [PresentationIntent.TableColumn.Alignment]
    let header: [AttributedString]
    /// Every row has one cell per column; cells the source left out are empty.
    let rows: [[AttributedString]]
}

enum MarkdownDocument {
    static let fileExtensions: Set<String> = ["md", "markdown"]

    static func isMarkdown(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }

    static func blocks(from markdown: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let document = try? AttributedString(markdown: markdown, options: options) else {
            return [.paragraph(AttributedString(markdown))]
        }
        let leaves = document.runs[\.presentationIntent].map { intent, range in
            // Components come innermost first; the tree is built outermost first.
            Leaf(path: ArraySlice((intent?.components ?? []).reversed()), text: AttributedString(document[range]))
        }
        return build(leaves)
    }

    /// Status bar count for a Markdown tab in preview: words of the source.
    static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    // MARK: Tree building

    /// A run of one presentation intent: the block components from the
    /// document root down, and the inline text inside.
    private struct Leaf {
        let path: ArraySlice<PresentationIntent.IntentType>
        let text: AttributedString
    }

    /// Consecutive leaves that share their outermost component form one block.
    private static func groups(_ leaves: [Leaf]) -> [(PresentationIntent.IntentType?, [Leaf])] {
        var groups: [(PresentationIntent.IntentType?, [Leaf])] = []
        for leaf in leaves {
            let head = leaf.path.first
            if let last = groups.last, let lastHead = last.0, let head, lastHead.identity == head.identity {
                groups[groups.count - 1].1.append(leaf)
            } else {
                groups.append((head, [leaf]))
            }
        }
        return groups
    }

    private static func children(_ leaves: [Leaf]) -> [Leaf] {
        leaves.map { Leaf(path: $0.path.dropFirst(), text: $0.text) }
    }

    private static func text(_ leaves: [Leaf]) -> AttributedString {
        leaves.reduce(into: AttributedString()) { $0.append($1.text) }
    }

    private static func build(_ leaves: [Leaf]) -> [MarkdownBlock] {
        groups(leaves).compactMap { head, leaves in
            guard let head else {
                // Outside every block: raw HTML blocks, shown as source.
                let raw = String(text(leaves).characters).trimmingCharacters(in: .newlines)
                return raw.isEmpty ? nil : .codeBlock(language: "html", code: raw)
            }
            switch head.kind {
            case .header(let level):
                return .heading(level: level, text: text(leaves))
            case .paragraph:
                return paragraph(text(leaves))
            case .codeBlock(let language):
                let code = String(text(leaves).characters)
                return .codeBlock(
                    language: language.flatMap { $0.isEmpty ? nil : $0 },
                    code: code.hasSuffix("\n") ? String(code.dropLast()) : code
                )
            case .thematicBreak:
                return .thematicBreak
            case .blockQuote:
                return .blockQuote(build(children(leaves)))
            case .orderedList, .unorderedList:
                let items = groups(children(leaves)).map { item, leaves in
                    var ordinal = 1
                    if case .listItem(let number)? = item?.kind { ordinal = number }
                    return MarkdownListItem(ordinal: ordinal, blocks: build(children(leaves)))
                }
                return .list(ordered: head.kind == .orderedList, items: items)
            case .table(let columns):
                return .table(table(columns: columns, rows: groups(children(leaves))))
            default:
                // listItem / table rows only occur under their containers;
                // anything newer the parser adds keeps its content.
                return paragraph(text(leaves))
            }
        }
    }

    private static func paragraph(_ text: AttributedString) -> MarkdownBlock {
        let visible = text.runs.filter { !String(text[$0.range].characters).allSatisfy(\.isWhitespace) }
        if !visible.isEmpty, visible.allSatisfy({ $0.imageURL != nil }) {
            return .image(alt: String(text.characters).trimmingCharacters(in: .whitespaces))
        }
        return .paragraph(text)
    }

    private static func table(
        columns: [PresentationIntent.TableColumn],
        rows: [(PresentationIntent.IntentType?, [Leaf])]
    ) -> MarkdownTable {
        var header: [AttributedString] = []
        var body: [[AttributedString]] = []
        for (row, leaves) in rows {
            var cells = Array(repeating: AttributedString(), count: columns.count)
            for (cell, leaves) in groups(children(leaves)) {
                guard case .tableCell(let column)? = cell?.kind, cells.indices.contains(column) else { continue }
                cells[column] = text(leaves)
            }
            if row?.kind == .tableHeaderRow {
                header = cells
            } else {
                body.append(cells)
            }
        }
        return MarkdownTable(alignments: columns.map(\.alignment), header: header, rows: body)
    }
}

// MARK: - Preview

/// Reading view of a Markdown tab, laid over its SourceEditor (which stays
/// mounted so undo and the caret survive). Parses off the main thread;
/// re-renders when the tab's storage is replaced (a reload from disk) or
/// edited, debounced, inside the same ScrollView so the offset is kept.
struct MarkdownPreview: View {
    let storage: NSTextStorage

    @State private var blocks: [MarkdownBlock] = []
    @State private var revision = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MarkdownBlockStack(blocks: blocks)
            }
            .textSelection(.enabled)
            .foregroundStyle(AppPalette.textBody)
            .tint(AppPalette.accent)
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .background(AppPalette.card)
        // Repository Markdown is no more trusted than terminal output.
        .environment(\.openURL, OpenURLAction { url in
            GhosttyOpenURLPolicy.handleUntrusted(url.absoluteString)
            return .handled
        })
        .task(id: ObjectIdentifier(storage)) {
            await render()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification, object: storage)) { _ in
            revision += 1
        }
        .task(id: revision) {
            guard revision > 0 else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await render()
        }
    }

    private func render() async {
        let text = storage.string
        let parsed = await Task.detached(priority: .userInitiated) {
            MarkdownDocument.blocks(from: text)
        }.value
        guard !Task.isCancelled else { return }
        blocks = parsed
    }
}

/// Blocks with the reading layout's spacing: 14 between blocks, 10 under a
/// heading, 28 above an H1 / H2 and 20 above smaller headings.
private struct MarkdownBlockStack: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
            MarkdownBlockView(block: block)
                .padding(.top, index == 0 ? 0 : spacing(above: block, after: blocks[index - 1]))
        }
    }

    private func spacing(above block: MarkdownBlock, after previous: MarkdownBlock) -> CGFloat {
        if case .heading(let level, _) = block { return level <= 2 ? 28 : 20 }
        if case .heading = previous { return 10 }
        return 14
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownInline.styled(text))
                .font(.system(size: Self.headingSize(level), weight: .semibold))
                .foregroundStyle(AppPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let text):
            MarkdownBodyText(text: text)

        case .image(let alt):
            HStack(spacing: 8) {
                Image(systemName: "photo")
                Text(alt.isEmpty ? "Image" : alt)
                    .lineLimit(2)
            }
            .font(.system(size: 13))
            .foregroundStyle(AppPalette.textFaint)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppPalette.windowBase)
            .clipShape(RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppSpacing.cornerRadius, style: .continuous)
                    .strokeBorder(AppPalette.border, lineWidth: 1)
            )

        case .codeBlock(_, let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(4)
                    .fixedSize()
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppPalette.windowBase)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AppPalette.border, lineWidth: 1)
            )

        case .blockQuote(let blocks):
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(AppPalette.chipBorder)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 0) {
                    MarkdownBlockStack(blocks: blocks)
                }
                .foregroundStyle(AppPalette.textMuted)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(item.ordinal)." : "•")
                            .font(.system(size: 15).monospacedDigit())
                            .foregroundStyle(AppPalette.textMuted)
                            .frame(minWidth: 16, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(item.blocks.enumerated()), id: \.offset) { _, block in
                                MarkdownBlockView(block: block)
                            }
                        }
                    }
                }
            }

        case .table(let table):
            MarkdownTableView(table: table)

        case .thematicBreak:
            Rectangle()
                .fill(AppPalette.divider)
                .frame(height: 1)
                .padding(.vertical, 6)
        }
    }

    private static func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: 26
        case 2: 18
        case 3: 16
        default: 15
        }
    }
}

/// Body copy: 15pt, line height ~1.75.
private struct MarkdownBodyText: View {
    let text: AttributedString
    var size: CGFloat = 15

    var body: some View {
        Text(MarkdownInline.styled(text))
            .font(.system(size: size))
            .lineSpacing(size * 0.55)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                    cellView(cell, column: column)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppPalette.textPrimary)
                }
            }
            .background(AppPalette.selected)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Rectangle()
                    .fill(AppPalette.divider)
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        cellView(cell, column: column)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AppPalette.border, lineWidth: 1)
        )
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cellView(_ cell: AttributedString, column: Int) -> some View {
        let alignment = table.alignments.indices.contains(column) ? table.alignments[column] : .left
        return MarkdownBodyText(text: cell, size: 14)
            .multilineTextAlignment(alignment == .right ? .trailing : alignment == .center ? .center : .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: alignment == .right ? .trailing : alignment == .center ? .center : .leading)
    }
}

/// Inline styling the parser leaves to the renderer. SwiftUI already draws
/// emphasis, strong, strikethrough and links (in the tint color) from the
/// parser's attributes; inline code gets the mono chip colors, and image alt
/// text inside a sentence is dimmed.
enum MarkdownInline {
    static func styled(_ text: AttributedString) -> AttributedString {
        var styled = text
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                styled[run.range].swiftUI.font = .system(size: 13, design: .monospaced)
                styled[run.range].swiftUI.foregroundColor = AppPalette.modified
                styled[run.range].swiftUI.backgroundColor = AppPalette.selected
            } else if run.imageURL != nil {
                styled[run.range].swiftUI.foregroundColor = AppPalette.textFaint
            }
        }
        return styled
    }
}
