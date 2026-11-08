import Darwin
import Foundation
import SystemConfiguration

/// Checks behind Settings › Remote access: can a phone reach this Mac over SSH
/// and run `openowl`? Every probe works without admin rights.
enum RemoteAccessReadiness {
    struct Snapshot: Equatable {
        var cli: CLIStatus
        var remoteLoginOn: Bool
        var tailscale: TailscaleStatus
        var lanIPv4: String?
        var user: String
        /// Bonjour name, e.g. `Sanvi-MacBook.local`.
        var localHostName: String?

        /// Host the phone should dial: the Tailscale address when there is one
        /// (works away from home), otherwise the Bonjour name (same network).
        var sshHost: String? {
            tailscale.address ?? localHostName
        }
    }

    enum CLIStatus: Equatable {
        case missing
        /// A symlink whose target is gone (repo moved, build cleaned).
        case broken(target: String)
        case installed(target: String)
    }

    enum TailscaleStatus: Equatable {
        case notInstalled
        case notConnected
        case connected(String)

        var address: String? {
            if case .connected(let address) = self { return address }
            return nil
        }
    }

    /// Where `scripts/install-cli.sh` links the CLI.
    static let cliPath = NSString(string: "~/.local/bin/openowl").expandingTildeInPath

    /// GUI apps don't inherit the shell's PATH, so look in the usual places:
    /// Homebrew (Intel / Apple silicon) and the CLI inside the app bundle.
    static let tailscaleBinaries = [
        "/usr/local/bin/tailscale",
        "/opt/homebrew/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    ]

    /// Runs `tailscale` and opens sockets; call off the main thread.
    static func probe() -> Snapshot {
        Snapshot(
            cli: cliStatus(at: cliPath),
            remoteLoginOn: isListening(port: 22),
            tailscale: tailscaleStatus(),
            lanIPv4: lanIPv4(from: interfaceIPv4Addresses()),
            user: NSUserName(),
            localHostName: (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" }
        )
    }

    static func cliStatus(at path: String) -> CLIStatus {
        let fileManager = FileManager.default
        // attributesOfItem doesn't follow the link, so a dangling symlink still
        // counts as present here and is reported as broken below.
        guard (try? fileManager.attributesOfItem(atPath: path)) != nil else { return .missing }
        let target = (try? fileManager.destinationOfSymbolicLink(atPath: path)) ?? path
        return fileManager.isExecutableFile(atPath: path) ? .installed(target: target) : .broken(target: target)
    }

    /// Remote Login is launchd's sshd socket on port 22. `systemsetup
    /// -getremotelogin` needs admin rights and `launchctl print
    /// system/com.openssh.sshd` is refused for normal users, so connect on
    /// loopback instead: launchd only listens there while Remote Login is on.
    static func isListening(port: UInt16, host: String = "127.0.0.1") -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return false }

        let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func tailscaleStatus() -> TailscaleStatus {
        guard let binary = tailscaleBinaries.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            return .notInstalled
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["ip", "-4"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            AppLogger.log("remote", "tailscale ip failed: %@", error.localizedDescription)
            return .notConnected
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let address = parseTailscaleIPv4(String(decoding: data, as: UTF8.self)) else {
            return .notConnected
        }
        return .connected(address)
    }

    /// `tailscale ip -4` prints one address per line.
    static func parseTailscaleIPv4(_ output: String) -> String? {
        output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: isIPv4)
    }

    /// First address on a wired / Wi-Fi interface (`en*`), skipping
    /// self-assigned 169.254.x.x addresses that nothing can route to.
    static func lanIPv4(from interfaces: [(name: String, address: String)]) -> String? {
        interfaces.first { $0.name.hasPrefix("en") && !$0.address.hasPrefix("169.254.") }?.address
    }

    static func connectCommands(user: String, host: String) -> [String] {
        [
            "ssh -t \(user)@\(host) openowl",
            "mosh \(user)@\(host) -- openowl"
        ]
    }

    private static func isIPv4(_ value: String) -> Bool {
        var address = in_addr()
        return inet_pton(AF_INET, value, &address) == 1
    }

    /// IPv4 addresses of interfaces that are up, in system order.
    private static func interfaceIPv4Addresses() -> [(name: String, address: String)] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var result: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let socketAddress = entry.ifa_addr,
                  socketAddress.pointee.sa_family == sa_family_t(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                socketAddress,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }
            result.append((String(cString: entry.ifa_name), String(cString: host)))
        }
        return result
    }
}
