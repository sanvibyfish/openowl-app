import Darwin
import Foundation

/// JSON-lines client for the dev app's control socket (never the release one).
public final class DevSocket {
    public static let path: String = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("com.openowl.app/control-dev.sock").path
    }()

    public let fd: Int32
    private var pending = Data()

    public init(path: String = DevSocket.path) throws {
        precondition(path.hasSuffix("control-dev.sock"), "spike only talks to the dev socket")
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            throw NSError(domain: "DevSocket", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "connect \(path) errno \(errno)"])
        }
    }

    deinit { close(fd) }

    public func send(_ object: [String: Any]) {
        var data = try! JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    /// Next message, or nil after `timeout` seconds.
    public func read(timeout: TimeInterval) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[..<newline]
                pending.removeSubrange(...newline)
                if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] {
                    return object
                }
                continue
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, Int32(remaining * 1000)) > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: 256 * 1024)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count <= 0 { return nil }
            pending.append(contentsOf: buffer[0..<count])
        }
    }

    /// Request/response, skipping stream frames ("t" messages).
    public func request(_ object: [String: Any], timeout: TimeInterval = 3) -> [String: Any]? {
        send(object)
        let deadline = Date().addingTimeInterval(timeout)
        while let message = read(timeout: deadline.timeIntervalSinceNow) {
            if message["t"] == nil { return message }
        }
        return nil
    }
}
