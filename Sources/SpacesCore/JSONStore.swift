import Foundation

/// Versioned JSON file: `{"schemaVersion": N, "data": ...}`. Atomic writes; migrations run on raw JSON before decoding.
public struct JSONStore<T: Codable> {
    public typealias Migration = (Any) throws -> Any   // transforms `data` from version v to v+1

    public let url: URL
    public let currentVersion: Int
    /// migrations[v] upgrades data at version v → v+1
    public let migrations: [Int: Migration]

    public init(url: URL, currentVersion: Int = 1, migrations: [Int: Migration] = [:]) {
        self.url = url; self.currentVersion = currentVersion; self.migrations = migrations
    }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }
    public static var decoder: JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }

    public enum StoreError: Error { case newerVersion(Int), missingMigration(Int), malformed }

    /// Returns nil if the file doesn't exist.
    public func load() throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try decode(Data(contentsOf: url))
    }

    public func decode(_ raw: Data) throws -> T {
        let obj = try JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed])
        var version = 0
        var data: Any = obj
        if let dict = obj as? [String: Any], let v = dict["schemaVersion"] as? Int, let d = dict["data"] {
            version = v; data = d
        }
        if version > currentVersion { throw StoreError.newerVersion(version) }
        if version == 0 { version = 1 } // legacy unwrapped file == v1
        while version < currentVersion {
            guard let m = migrations[version] else { throw StoreError.missingMigration(version) }
            data = try m(data); version += 1
        }
        let bytes = try JSONSerialization.data(withJSONObject: data, options: [.fragmentsAllowed])
        return try Self.decoder.decode(T.self, from: bytes)
    }

    public func encode(_ value: T) throws -> Data {
        let inner = try Self.encoder.encode(value)
        let obj = try JSONSerialization.jsonObject(with: inner, options: [.fragmentsAllowed])
        return try JSONSerialization.data(withJSONObject: ["schemaVersion": currentVersion, "data": obj],
                                          options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    }

    public func save(_ value: T) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(value).write(to: url, options: .atomic)
    }
}
