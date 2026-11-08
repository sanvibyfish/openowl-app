import Testing
import Foundation
import SwiftUI
@testable import openOwl

/// Markdown → blocks for the preview (REQ-011 T7): the system parser's
/// presentation intents walked into headings, lists, code, quotes, tables.
@Suite("MarkdownPreview")
struct MarkdownPreviewTests {

    private func plain(_ text: AttributedString) -> String {
        String(text.characters)
    }

    private func paragraphText(_ block: MarkdownBlock?) -> String? {
        guard case .paragraph(let text)? = block else { return nil }
        return plain(text)
    }

    @Test func headingsAndParagraphs() {
        let blocks = MarkdownDocument.blocks(from: "# Title\n\nFirst *para*.\n\n## Section\n\n### Sub\n\nSecond.")
        #expect(blocks.count == 5)
        guard case .heading(1, let title) = blocks[0],
              case .heading(2, let section) = blocks[2],
              case .heading(3, let sub) = blocks[3] else {
            Issue.record("unexpected blocks \(blocks)")
            return
        }
        #expect(plain(title) == "Title")
        #expect(plain(section) == "Section")
        #expect(plain(sub) == "Sub")
        #expect(paragraphText(blocks[1]) == "First para.")
        #expect(paragraphText(blocks[4]) == "Second.")
    }

    @Test func inlineCodeAndLinksKeepTheirAttributes() throws {
        let blocks = MarkdownDocument.blocks(from: "Run `make` or see [docs](https://example.com/docs).")
        guard case .paragraph(let text)? = blocks.first else {
            Issue.record("expected a paragraph, got \(blocks)")
            return
        }
        #expect(plain(text) == "Run make or see docs.")
        let code = try #require(text.runs.first { $0.inlinePresentationIntent?.contains(.code) == true })
        #expect(String(text[code.range].characters) == "make")
        let link = try #require(text.runs.first { $0.link != nil })
        #expect(String(text[link.range].characters) == "docs")
        #expect(link.link == URL(string: "https://example.com/docs"))

        // The renderer turns inline code into the mono chip and leaves links alone.
        let styled = MarkdownInline.styled(text)
        let styledCode = try #require(styled.runs.first { $0.inlinePresentationIntent?.contains(.code) == true })
        typealias Background = AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute
        #expect(styledCode[Background.self] != nil)
        #expect(styled.runs.first { $0.link != nil }?[Background.self] == nil)
    }

    @Test func nestedListsKeepTheirStructure() {
        let markdown = """
        - one
        - two
          - nested
          1. ordered
        - three
        """
        let blocks = MarkdownDocument.blocks(from: markdown)
        guard blocks.count == 1, case .list(false, let items) = blocks[0] else {
            Issue.record("expected one unordered list, got \(blocks)")
            return
        }
        #expect(items.count == 3)
        #expect(items.map { paragraphText($0.blocks.first) } == ["one", "two", "three"])

        let second = items[1].blocks
        #expect(second.count == 3)
        guard case .list(false, let nested) = second[1], case .list(true, let ordered) = second[2] else {
            Issue.record("expected an unordered then an ordered sublist, got \(second)")
            return
        }
        #expect(nested.map { paragraphText($0.blocks.first) } == ["nested"])
        #expect(ordered.map { paragraphText($0.blocks.first) } == ["ordered"])
        #expect(ordered.map(\.ordinal) == [1])
    }

    @Test func orderedListKeepsTheSourceNumbering() {
        let blocks = MarkdownDocument.blocks(from: "3. three\n4. four")
        guard case .list(true, let items)? = blocks.first else {
            Issue.record("expected an ordered list, got \(blocks)")
            return
        }
        #expect(items.map(\.ordinal) == [3, 4])
    }

    @Test func codeFences() {
        let blocks = MarkdownDocument.blocks(from: "```swift\nlet x = 1\nlet y = 2\n```\n\n```\nplain\n```")
        #expect(blocks == [
            .codeBlock(language: "swift", code: "let x = 1\nlet y = 2"),
            .codeBlock(language: nil, code: "plain"),
        ])
    }

    @Test func blockQuotesNest() {
        let blocks = MarkdownDocument.blocks(from: "> quoted\n>\n> > deeper")
        guard blocks.count == 1, case .blockQuote(let outer) = blocks[0] else {
            Issue.record("expected one quote, got \(blocks)")
            return
        }
        #expect(paragraphText(outer.first) == "quoted")
        guard outer.count == 2, case .blockQuote(let inner) = outer[1] else {
            Issue.record("expected a nested quote, got \(outer)")
            return
        }
        #expect(paragraphText(inner.first) == "deeper")
    }

    @Test func tablesFillEveryColumn() {
        let markdown = """
        | Name | Size |
        |:-----|-----:|
        | a    | 1    |
        |      | 2    |
        """
        let blocks = MarkdownDocument.blocks(from: markdown)
        guard blocks.count == 1, case .table(let table) = blocks[0] else {
            Issue.record("expected a table, got \(blocks)")
            return
        }
        #expect(table.alignments == [.left, .right])
        #expect(table.header.map(plain) == ["Name", "Size"])
        #expect(table.rows.map { $0.map(plain) } == [["a", "1"], ["", "2"]])
    }

    @Test func breaksImagesAndHTML() {
        let markdown = """
        Above

        ---

        ![Architecture diagram](docs/arch.png)

        <div align="center">hi</div>
        """
        let blocks = MarkdownDocument.blocks(from: markdown)
        #expect(blocks.count == 4)
        #expect(paragraphText(blocks.first) == "Above")
        #expect(blocks.dropFirst().first == .thematicBreak)
        #expect(blocks.dropFirst(2).first == .image(alt: "Architecture diagram"))
        #expect(blocks.last == .codeBlock(language: "html", code: "<div align=\"center\">hi</div>"))
    }

    @Test func imageInsideASentenceStaysInline() {
        let blocks = MarkdownDocument.blocks(from: "See ![logo](logo.png) here.")
        #expect(paragraphText(blocks.first) == "See logo here.")
    }

    @Test func wordCount() {
        #expect(MarkdownDocument.wordCount("") == 0)
        #expect(MarkdownDocument.wordCount("# Hello world\n\n- one, two-three.") == 5)
        #expect(MarkdownDocument.wordCount("word") == 1)
    }

    @Test func markdownExtensions() {
        #expect(MarkdownDocument.isMarkdown(URL(fileURLWithPath: "/p/CLAUDE.md")))
        #expect(MarkdownDocument.isMarkdown(URL(fileURLWithPath: "/p/notes.MARKDOWN")))
        #expect(!MarkdownDocument.isMarkdown(URL(fileURLWithPath: "/p/a.swift")))
        #expect(!MarkdownDocument.isMarkdown(URL(fileURLWithPath: "/p/md")))
    }
}
