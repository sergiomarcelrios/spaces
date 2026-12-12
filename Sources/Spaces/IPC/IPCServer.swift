import Foundation
import SpacesCore

/// Unix-socket server for `spacesctl`. Commands are registered as word paths (e.g. ["space","goto"]);
/// the longest registered prefix of the request args wins and gets the remaining args.
final class IPCServer {
    static let shared = IPCServer()

    struct CommandError: Error, CustomStringConvertible {
        let description: String
        init(_ s: String) { description = s }
    }

    typealias Handler = ([String]) throws -> Any

    private struct Entry { let path: [String]; let help: String; let onMain: Bool; let handler: Handler }
    private var entries: [Entry] = []
    private let lock = NSLock()
    private var listenFD: Int32 = -1

    /// Register a command. `onMain` handlers run synchronously on the main thread; others on the connection thread
    /// (they may block/wait and hop to main themselves with `IPCServer.main { }`).
    func register(_ path: String, help: String = "", onMain: Bool = true, _ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        entries.append(Entry(path: path.split(separator: " ").map(String.init), help: help, onMain: onMain, handler: handler))
    }

    static func main<T>(_ body: () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try body() }
        return try DispatchQueue.main.sync(execute: body)
    }

    func start() {
        try? FileManager.default.createDirectory(at: IPC.supportDir, withIntermediateDirectories: true)
        let path = IPC.socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { Log.error("ipc: socket failed"); return }
        var addr = IPC.makeAddress(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0, listen(fd, 16) == 0 else { Log.error("ipc: bind/listen failed errno=\(errno)"); close(fd); return }
        chmod(path, 0o600)
        listenFD = fd
        register("help", help: "list commands") { [weak self] _ in
            guard let self else { return [] }
            self.lock.lock(); defer { self.lock.unlock() }
            return self.entries.map { ($0.path.joined(separator: " ") + ($0.help.isEmpty ? "" : "  — \($0.help)")) }.sorted()
        }
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
        Log.info("ipc: listening on \(path)")
    }

    private func acceptLoop() {
        while true {
            let c = accept(listenFD, nil, nil)
            if c < 0 { if errno == EINTR { continue }; Log.error("ipc: accept errno=\(errno)"); return }
            Thread.detachNewThread { [weak self] in self?.serve(c) }
        }
    }

    /// Set once every module has registered its commands; requests wait for it (≤15 s) so nothing races startup.
    private let readySem = DispatchSemaphore(value: 0)
    private var isReady = false
    func markReady() { guard !isReady else { return }; isReady = true; readySem.signal() }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        if !isReady, readySem.wait(timeout: .now() + 15) == .success { readySem.signal() }
        var response: [String: Any]
        if let line = IPC.readLine(fd: fd),
           let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
           let args = obj["args"] as? [String] {
            response = dispatch(args)
        } else {
            response = ["ok": false, "error": "bad request"]
        }
        var data = (try? JSONSerialization.data(withJSONObject: sanitize(response), options: [.sortedKeys])) ?? Data("{\"ok\":false,\"error\":\"encode\"}".utf8)
        data.append(0x0A)
        IPC.writeAll(fd: fd, data)
    }

    func dispatch(_ args: [String]) -> [String: Any] {
        lock.lock()
        let match = entries
            .filter { $0.path.count <= args.count && Array(args.prefix($0.path.count)) == $0.path }
            .max { $0.path.count < $1.path.count }
        lock.unlock()
        guard let e = match else { return ["ok": false, "error": "unknown command: \(args.joined(separator: " ")) (try `help`)"] }
        let rest = Array(args.dropFirst(e.path.count))
        do {
            let r = e.onMain ? try IPCServer.main { try e.handler(rest) } : try e.handler(rest)
            return ["ok": true, "result": r]
        } catch {
            return ["ok": false, "error": "\(error)"]
        }
    }

    /// Make arbitrary values JSON-safe.
    private func sanitize(_ v: Any) -> Any {
        switch v {
        case let d as [String: Any]: return d.mapValues { sanitize($0) }
        case let a as [Any]: return a.map { sanitize($0) }
        case let s as String: return s
        case let b as Bool: return b
        case let n as NSNumber: return n.doubleValue.isFinite ? n : NSNull()
        case let i as Int: return i
        case let d as Double: return d.isFinite ? d : NSNull()
        case let c as CGFloat: return Double(c).isFinite ? Double(c) : NSNull()
        case let r as CGRect: return ["x": r.origin.x, "y": r.origin.y, "w": r.width, "h": r.height]
        case let p as CGPoint: return ["x": p.x, "y": p.y]
        case is NSNull: return v
        case Optional<Any>.none: return NSNull()
        default: return "\(v)"
        }
    }
}

func argInt(_ args: [String], _ i: Int, _ name: String) throws -> Int {
    guard i < args.count, let v = Int(args[i]) else { throw IPCServer.CommandError("missing/invalid <\(name)>") }
    return v
}

func arg(_ args: [String], _ i: Int, _ name: String) throws -> String {
    guard i < args.count else { throw IPCServer.CommandError("missing <\(name)>") }
    return args[i]
}
