import Darwin
import Foundation

/// A thin JSON-lines client for openOwl's control socket.
///
/// The socket is a unix domain socket in Application Support, 0600, so "auth" is
/// simply "you are this user". Everything is blocking except where a caller asks
/// for non-blocking mode (attach polls its fds itself).
final class ControlClient {
    static var defaultSocketPath: String {
        if let override = ProcessInfo.processInfo.environment["OPENOWL_CONTROL_SOCKET"],
           !override.isEmpty {
            return override
        }
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        return support
            .appendingPathComponent("com.openowl.app", isDirectory: true)
            .appendingPathComponent("control.sock").path
    }

    let fd: Int32
    private var pending = Data()

    init?(path: String = ControlClient.defaultSocketPath) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }

        let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            return nil
        }
        self.fd = fd
    }

    deinit {
        close(fd)
    }

    func setNonBlocking() {
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    }

    @discardableResult
    func send(_ object: [String: Any]) -> Bool {
        guard JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object) else {
            return false
        }
        data.append(0x0A)
        return writeAll(data)
    }

    private func writeAll(_ data: Data) -> Bool {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return write(fd, base.advanced(by: offset), raw.count - offset)
            }
            if written <= 0 {
                if errno == EAGAIN {
                    usleep(2000)
                    continue
                }
                return false
            }
            offset += written
        }
        return true
    }

    /// Reads whatever is available and returns every complete JSON message.
    func drainMessages() -> [[String: Any]] {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = read(fd, &buffer, buffer.count)
        if count > 0 {
            pending.append(contentsOf: buffer[0..<count])
        } else if count == 0 {
            return []
        }

        var messages: [[String: Any]] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[..<newline]
            pending.removeSubrange(...newline)
            guard !line.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                continue
            }
            messages.append(object)
        }
        return messages
    }

    /// Blocking read of the next complete message (used by non-interactive ops).
    func readMessage() -> [String: Any]? {
        while true {
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { return nil }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[..<newline]
                pending.removeSubrange(...newline)
                guard !line.isEmpty,
                      let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                    continue
                }
                return object
            }
        }
    }

    /// Convenience for one-shot request/response ops.
    func request(_ object: [String: Any]) -> [String: Any]? {
        guard send(object) else { return nil }
        while let message = readMessage() {
            // Skip stream frames that can arrive before the reply on attach.
            if message["t"] != nil { continue }
            return message
        }
        return nil
    }
}
