import Darwin
import Foundation
import Testing
@testable import openOwl

/// Desktop-side bookkeeping for remote takeovers (REQ-010 / REQ-011 R1).
@Suite("RemoteOwners")
struct RemoteOwnersTests {

    @Test func recordsNewOwnerFromNow() {
        var owners: [UUID: RemoteOwner] = [:]
        let pane = UUID()
        let now = Date(timeIntervalSince1970: 1_000)
        owners.record(paneID: pane, cols: 47, rows: 22, pinned: false, now: now)
        #expect(owners[pane] == RemoteOwner(cols: 47, rows: 22, since: now, pinned: false))
    }

    @Test func resizeKeepsAttachTime() {
        var owners: [UUID: RemoteOwner] = [:]
        let pane = UUID()
        let attach = Date(timeIntervalSince1970: 1_000)
        owners.record(paneID: pane, cols: 47, rows: 22, pinned: false, now: attach)
        owners.record(paneID: pane, cols: 80, rows: 30, pinned: false, now: attach.addingTimeInterval(300))
        #expect(owners[pane] == RemoteOwner(cols: 80, rows: 30, since: attach, pinned: false))
    }

    @Test func bannerDetailShowsSizeOnlyWhenRemoteOwnsIt() {
        let since = Date(timeIntervalSince1970: 1_000)
        let now = since.addingTimeInterval(18 * 60 + 30)
        let owning = RemoteOwner(cols: 47, rows: 22, since: since, pinned: false)
        let pinned = RemoteOwner(cols: 120, rows: 40, since: since, pinned: true)
        #expect(RemoteTakeoverBanner.detail(for: owning, now: now) == "openowl attach · 47×22 · 18 min")
        #expect(RemoteTakeoverBanner.detail(for: pinned, now: now) == "openowl attach · 18 min")
    }

    @Test func durationLabel() {
        let since = Date(timeIntervalSince1970: 1_000)
        #expect(RemoteTakeoverBanner.durationLabel(since: since, now: since.addingTimeInterval(20)) == "just now")
        #expect(RemoteTakeoverBanner.durationLabel(since: since, now: since.addingTimeInterval(59 * 60)) == "59 min")
        #expect(RemoteTakeoverBanner.durationLabel(since: since, now: since.addingTimeInterval(120 * 60)) == "2 h")
        #expect(RemoteTakeoverBanner.durationLabel(since: since, now: since.addingTimeInterval(125 * 60)) == "2 h 5 min")
    }
}

@Suite("RemoteTakeoverLog")
struct RemoteTakeoverLogTests {

    private func entry(_ index: Int, state: RemoteTakeover.State = .attached) -> RemoteTakeover {
        RemoteTakeover(
            paneTitle: "pane \(index)",
            spaceName: "space",
            cols: 47,
            rows: 22,
            pinned: false,
            state: state,
            date: Date(timeIntervalSince1970: TimeInterval(index))
        )
    }

    @Test func newestFirstAndCappedAtLimit() {
        let log = RemoteTakeoverLog()
        for index in 0..<(RemoteTakeoverLog.limit + 5) {
            log.record(entry(index))
        }
        #expect(log.entries.count == RemoteTakeoverLog.limit)
        #expect(log.entries.first?.paneTitle == "pane \(RemoteTakeoverLog.limit + 4)")
        #expect(log.entries.last?.paneTitle == "pane 5")
    }

    @Test func leftEntryIsANewRow() {
        let attached = entry(1)
        let left = attached.left(at: Date(timeIntervalSince1970: 99))
        #expect(left.id != attached.id)
        #expect(left.state == .left)
        #expect(left.paneTitle == attached.paneTitle)
        #expect(left.cols == attached.cols && left.rows == attached.rows)
    }
}

@Suite("RemoteAccessReadiness")
struct RemoteAccessReadinessTests {

    @Test func parsesTailscaleAddress() {
        #expect(RemoteAccessReadiness.parseTailscaleIPv4("100.101.102.103\n") == "100.101.102.103")
        #expect(RemoteAccessReadiness.parseTailscaleIPv4("  100.64.0.1  \n100.64.0.2\n") == "100.64.0.1")
        #expect(RemoteAccessReadiness.parseTailscaleIPv4("") == nil)
        #expect(RemoteAccessReadiness.parseTailscaleIPv4("no current Tailscale IPs; state: NeedsLogin\n") == nil)
    }

    @Test func picksLanAddressOnEnInterface() {
        let interfaces: [(name: String, address: String)] = [
            ("lo0", "127.0.0.1"),
            ("utun4", "100.70.1.2"),
            ("en1", "169.254.10.20"),
            ("en0", "192.168.50.192")
        ]
        #expect(RemoteAccessReadiness.lanIPv4(from: interfaces) == "192.168.50.192")
        #expect(RemoteAccessReadiness.lanIPv4(from: [("lo0", "127.0.0.1")]) == nil)
    }

    @Test func connectCommandsUseUserAndHost() {
        #expect(RemoteAccessReadiness.connectCommands(user: "sanvi", host: "Mac.local") == [
            "ssh -t sanvi@Mac.local openowl",
            "mosh sanvi@Mac.local -- openowl"
        ])
    }

    @Test func sshHostPrefersTailscale() {
        var snapshot = RemoteAccessReadiness.Snapshot(
            cli: .missing,
            remoteLoginOn: true,
            tailscale: .connected("100.64.0.1"),
            lanIPv4: "192.168.1.2",
            user: "me",
            localHostName: "Mac.local"
        )
        #expect(snapshot.sshHost == "100.64.0.1")
        snapshot.tailscale = .notConnected
        #expect(snapshot.sshHost == "Mac.local")
    }

    @Test func cliStatusFollowsSymlink() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openowl-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let link = dir.appendingPathComponent("openowl").path
        #expect(RemoteAccessReadiness.cliStatus(at: link) == .missing)

        let binary = dir.appendingPathComponent("real-openowl").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: binary)
        #expect(RemoteAccessReadiness.cliStatus(at: link) == .broken(target: binary))

        FileManager.default.createFile(atPath: binary, contents: Data("#!/bin/sh\n".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary)
        #expect(RemoteAccessReadiness.cliStatus(at: link) == .installed(target: binary))
    }

    @Test func detectsListeningPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try #require(bound == 0)
        try #require(listen(fd, 1) == 0)

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        let port = UInt16(bigEndian: actual.sin_port)
        #expect(RemoteAccessReadiness.isListening(port: port))

        close(fd)
        #expect(!RemoteAccessReadiness.isListening(port: port))
    }
}
