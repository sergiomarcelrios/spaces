import Foundation
import os

/// File + unified logging. File: ~/Library/Logs/Spaces/spaces.log (rotated at 5 MB).
enum Log {
    private static let osLog = Logger(subsystem: "io.github.sergiomarcelrios.spaces", category: "app")
    private static let queue = DispatchQueue(label: "spaces.log")
    static let fileURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Spaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("spaces.log")
    }()
    private static let fmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func info(_ s: String) { write("INFO", s); osLog.info("\(s, privacy: .public)") }
    static func warn(_ s: String) { write("WARN", s); osLog.warning("\(s, privacy: .public)") }
    static func error(_ s: String) { write("ERROR", s); osLog.error("\(s, privacy: .public)") }

    private static func write(_ level: String, _ s: String) {
        let line = "\(fmt.string(from: Date())) [\(level)] \(s)\n"
        queue.async {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? Int, size > 5_000_000 {
                let old = fileURL.deletingPathExtension().appendingPathExtension("1.log")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: fileURL, to: old)
            }
            if let h = try? FileHandle(forWritingTo: fileURL) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: fileURL)
            }
        }
    }
}
