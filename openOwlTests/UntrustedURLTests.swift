import Testing
import Foundation
@testable import openOwl

/// Terminal output is untrusted, so `UntrustedURL` decides what may reach
/// Launch Services. Nothing here touches the UI: only the policy is exercised.
@Suite("UntrustedURL")
struct UntrustedURLTests {

    // MARK: - Denials

    @Test func rejectsEmptyTarget() {
        #expect(UntrustedURL("").decision == .deny(.malformedURL))
    }

    @Test func rejectsSchemeLessTarget() {
        // Relative references must not be reinterpreted as local paths later.
        #expect(UntrustedURL("example.com/path").decision == .deny(.malformedURL))
        #expect(UntrustedURL("/tmp/file.txt").decision == .deny(.malformedURL))
    }

    @Test func rejectsControlAndInvisibleCharacters() {
        for target in [
            "https://example.com/\nhttps://evil.test",
            "https://exam\u{202E}ple.com",
            "https://example.com/\u{200B}",
            "\u{FEFF}https://example.com"
        ] {
            #expect(UntrustedURL(target).decision == .deny(.unsafeCharacters))
        }
    }

    @Test func rejectsWebURLWithoutHost() {
        #expect(UntrustedURL("https:relative").decision == .deny(.invalidWebURL))
    }

    @Test func rejectsEmptyMailto() {
        #expect(UntrustedURL("mailto:").decision == .deny(.malformedURL))
    }

    @Test func rejectsMissingFile() {
        let target = URL(fileURLWithPath: "/tmp/openowl-does-not-exist-\(UUID().uuidString)")
        #expect(UntrustedURL(target.absoluteString).decision == .deny(.inaccessibleFile))
    }

    @Test func rejectsExecutableFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-untrusted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let script = dir.appendingPathComponent("run.sh")
        try "#!/bin/sh\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        #expect(UntrustedURL(script.absoluteString).decision == .deny(.unsafeFile))
    }

    @Test func rejectsApplicationBundle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-untrusted-\(UUID().uuidString)")
        let bundle = dir.appendingPathComponent("Thing.app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(UntrustedURL(bundle.absoluteString).decision == .deny(.unsafeFile))
    }

    // MARK: - Allows

    @Test func allowsWebURLWithHost() {
        let decision = UntrustedURL("https://ghostty.org/docs").decision
        #expect(decision == .allow(URL(string: "https://ghostty.org/docs")!))
    }

    @Test func allowsMailtoWithAddress() {
        let decision = UntrustedURL("mailto:dev@example.com").decision
        #expect(decision == .allow(URL(string: "mailto:dev@example.com")!))
    }

    @Test func allowsRegularFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-untrusted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("notes.txt")
        try "hello\n".write(to: file, atomically: true, encoding: .utf8)

        guard case .allow(let url) = UntrustedURL(file.absoluteString).decision else {
            Issue.record("expected a regular text file to be allowed")
            return
        }
        #expect(url.lastPathComponent == "notes.txt")
    }

    @Test func allowsPlainDirectory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-untrusted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        guard case .allow = UntrustedURL(dir.absoluteString).decision else {
            Issue.record("expected a plain directory to be allowed")
            return
        }
    }

    // MARK: - Confirmation

    @Test func customSchemeRequiresConfirmation() {
        guard case .confirm(let url) = UntrustedURL("openowl-test://action/run").decision else {
            Issue.record("expected a custom scheme to require confirmation")
            return
        }
        #expect(url.scheme == "openowl-test")
    }

    // MARK: - Display

    @Test func displayStringEscapesUnsafeScalars() {
        let display = UntrustedURL("https://example.com/\u{202E}abc").displayString
        #expect(display.contains("\\u{202E}"))
    }
}
