import Testing
import AppKit
import Foundation
@testable import openOwl

/// Covers the MIME/pasteboard half of libghostty 1.4's clipboard API
/// (`GhosttyClipboard`). The C marshalling in `completeClipboardRequest` needs a
/// live surface, so it is exercised through the app instead of unit tests.
@Suite("GhosttyClipboard")
struct GhosttyClipboardTests {

    /// Private pasteboard so tests never touch the user's real clipboard.
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("com.openowl.tests.\(UUID().uuidString)"))
    }

    // MARK: - pasteboard(for:)

    @Test func standardLocationUsesGeneralPasteboard() {
        #expect(GhosttyClipboard.pasteboard(for: GHOSTTY_CLIPBOARD_STANDARD) === NSPasteboard.general)
    }

    @Test func selectionLocationUsesDedicatedPasteboard() {
        #expect(GhosttyClipboard.pasteboard(for: GHOSTTY_CLIPBOARD_SELECTION) === GhosttyClipboard.selectionPasteboard)
    }

    @Test func primaryLocationIsUnsupportedOnMacOS() {
        #expect(GhosttyClipboard.pasteboard(for: GHOSTTY_CLIPBOARD_PRIMARY) == nil)
    }

    // MARK: - plainText

    @Test func plainTextReadsString() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("hello terminal", forType: .string)

        #expect(GhosttyClipboard.plainText(from: pb) == "hello terminal")
    }

    @Test func plainTextEscapesCopiedFilePaths() {
        let pb = makePasteboard()
        pb.clearContents()
        let item = NSPasteboardItem()
        // The test host is sandboxed, so write the URL as a string: asking for
        // the file-url flavor's property list needs a sandbox extension.
        item.setString(
            URL(fileURLWithPath: "/tmp/some dir/file.txt").absoluteString,
            forType: .fileURL
        )
        pb.writeObjects([item])

        let text = GhosttyClipboard.plainText(from: pb)
        #expect(text == #"/tmp/some\ dir/file.txt"#)
    }

    @Test func plainTextEmptyWhenPasteboardHasNoText() {
        let pb = makePasteboard()
        pb.clearContents()

        #expect(GhosttyClipboard.plainText(from: pb) == nil)
    }

    // MARK: - data(forMime:)

    @Test func dataForPlainTextMimeReturnsUTF8Payload() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("你好", forType: .string)

        for mime in ["text/plain", "text/plain;charset=utf-8"] {
            let data = GhosttyClipboard.data(forMime: mime, from: pb)
            #expect(data == Data("你好".utf8))
        }
    }

    @Test func dataForUriListReturnsCRLFTerminatedURLs() {
        let pb = makePasteboard()
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(
            URL(fileURLWithPath: "/tmp/one.txt").absoluteString,
            forType: .fileURL
        )
        pb.writeObjects([item])

        let data = GhosttyClipboard.data(forMime: "text/uri-list", from: pb)
        let text = data.flatMap { String(data: $0, encoding: .utf8) }
        #expect(text == "file:///tmp/one.txt\r\n")
    }

    @Test func unsupportedMimeReturnsNil() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("text only", forType: .string)

        #expect(GhosttyClipboard.data(forMime: "image/png", from: pb) == nil)
    }

    // MARK: - representations(forMimes:)

    @Test func representationsHonorsRequestedOrder() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("plain", forType: .string)

        let contents = GhosttyClipboard.representations(
            forMimes: ["text/plain", "image/png"],
            from: pb
        )

        #expect(contents.count == 1)
        #expect(contents.first?.mime == "text/plain")
        #expect(contents.first?.data == Data("plain".utf8))
    }

    @Test func representationsDeduplicatesMimeTypes() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("plain", forType: .string)

        let contents = GhosttyClipboard.representations(
            forMimes: ["text/plain", "text/plain"],
            from: pb
        )

        #expect(contents.count == 1)
    }

    @Test func emptyMimeRequestFallsBackToPlainText() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("fallback", forType: .string)

        let contents = GhosttyClipboard.representations(forMimes: [], from: pb)

        #expect(contents.count == 1)
        #expect(contents.first?.mime == "text/plain")
    }

    @Test func representationsEmptyWhenPasteboardCannotServe() {
        let pb = makePasteboard()
        pb.clearContents()

        let contents = GhosttyClipboard.representations(forMimes: ["text/plain"], from: pb)
        #expect(contents.isEmpty)
    }

    // MARK: - availableMimes

    @Test func availableMimesReportsPlainTextForStrings() {
        let pb = makePasteboard()
        pb.clearContents()
        pb.setString("text", forType: .string)

        let mimes = GhosttyClipboard.availableMimes(from: pb)
        #expect(mimes.contains("text/plain"))
    }

    @Test func availableMimesReportsUriListForFileCopies() {
        let pb = makePasteboard()
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(
            URL(fileURLWithPath: "/tmp/file.txt").absoluteString,
            forType: .fileURL
        )
        pb.writeObjects([item])

        let mimes = GhosttyClipboard.availableMimes(from: pb)
        #expect(mimes.contains("text/plain"))
        #expect(mimes.contains("text/uri-list"))
    }

    @Test func availableMimesIsEmptyForEmptyPasteboard() {
        let pb = makePasteboard()
        pb.clearContents()

        #expect(GhosttyClipboard.availableMimes(from: pb).isEmpty)
    }
}
