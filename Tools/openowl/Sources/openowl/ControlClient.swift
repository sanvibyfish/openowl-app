import Darwin
import Foundation

/// A thin JSON-lines client for openOwl's control socket.
///
/// The socket is a unix domain socket in Application Support, 0600, so "auth" is
/// simply "you are this user". Everything is blocking except where a caller asks
/// for non-blocking mode (attach polls its fds itself).
enum ControlError: Error, CustomStringConvertible {
    /// The socket file does not exist: openOwl has never run with remote support.
    case noSocket(path: String)
    /// The file exists but nothing is listening: leftover from a dead process.
    case staleSocket(path: String)
    /// Anything else (permissions, EMFILE, ...).
    case failed(path: String, errno: Int32)

    var description: String {
        switch self {
        case .noSocket(let path):
            return "control socket not found at \(path)"
        case .staleSocket(let path):
            return "socket exists but nothing is listening at \(path) — openOwl is not running (or it is an older build without the remote panel)"
        case .failed(let path, let code):
            return "cannot connect to \(path) (errno \(code): \(String(cString: strerror(code))))"
        }
    }

    /// One-line hint shown next to the error.
    var hint: String {
        switch self {
        case .noSocket:
            return "启动包含远程面板的 openOwl（1.1.9 及以上）后再试"
        case .staleSocket:
            return "socket 是上次进程残留的；启动新版 openOwl 后它会被接管"
        case .failed:
            return "检查 openOwl 是否在运行，以及 socket 权限"
        }
    }
}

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

    init(path: String = ControlClient.defaultSocketPath) throws {
        // Distinguish "never existed" from "left behind", because the fixes differ.
        guard FileManager.default.fileExists(atPath: path) else {
            throw ControlError.noSocket(path: path)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError.failed(path: path, errno: errno) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            throw ControlError.failed(path: path, errno: ENAMETOOLONG)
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
            let code = errno
            close(fd)
            if code == ECONNREFUSED || code == ENOENT {
                throw ControlError.staleSocket(path: path)
            }
            throw ControlError.failed(path: path, errno: code)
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
