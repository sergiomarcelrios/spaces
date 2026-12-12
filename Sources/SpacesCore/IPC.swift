import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Local control channel between the running app and `spacesctl`.
/// Protocol: one JSON line request `{"args":[...]}` → one JSON line response `{"ok":bool,"result":any,"error":string?}`.
public enum IPC {
    public static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // `--demo` keeps its own data so trying the app never touches a real setup (see Demo.swift).
        let demo = ProcessInfo.processInfo.arguments.contains("--demo")
        return base.appendingPathComponent(demo ? "Spaces Demo" : "Spaces", isDirectory: true)
    }

    public static var socketPath: String { supportDir.appendingPathComponent("ctl.sock").path }

    public static func makeAddress(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.prefix(raw.count - 1).enumerated() { raw[i] = b }
        }
        return addr
    }

    public static func readLine(fd: Int32, limit: Int = 64 << 20) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while data.count < limit {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[n - 1] == 0x0A { break }
        }
        if data.last == 0x0A { data.removeLast() }
        return data.isEmpty ? nil : data
    }

    public static func writeAll(fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return }
                off += n
            }
        }
    }

    public enum ClientError: Error, CustomStringConvertible {
        case connect(String), noResponse
        public var description: String {
            switch self {
            case .connect(let s): return "cannot connect to Spaces app (\(s)). Is it running?"
            case .noResponse: return "no response from Spaces app"
            }
        }
    }

    /// Sends args, returns the raw JSON response line.
    public static func send(_ args: [String], timeout: TimeInterval = 30) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ClientError.connect("socket()") }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = makeAddress(socketPath)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { throw ClientError.connect(String(cString: strerror(errno))) }
        var req = try JSONSerialization.data(withJSONObject: ["args": args])
        req.append(0x0A)
        writeAll(fd: fd, req)
        guard let resp = readLine(fd: fd) else { throw ClientError.noResponse }
        return resp
    }
}
