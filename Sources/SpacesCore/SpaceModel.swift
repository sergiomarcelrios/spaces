import Foundation

/// A live Space as reported by CGS (not persisted).
public struct LiveSpace: Equatable, Codable, Sendable {
    public var uuid: String
    public var id: Int            // ManagedSpaceID
    public var displayUUID: String
    public var indexOnDisplay: Int  // 1-based among *all* spaces on the display (incl. fullscreen)
    public var desktopNumber: Int   // 1-based among regular desktops on the display (0 for fullscreen)
    public var globalIndex: Int     // 1-based across all displays (regular desktops only; 0 for fullscreen)
    public var isCurrent: Bool
    public var isFullscreen: Bool
    /// 1-based desktop number in raw CGS display order — what "Switch to Desktop N" (⌃N) addresses.
    public var cgsDesktopNumber: Int = 0

    public init(uuid: String, id: Int, displayUUID: String, indexOnDisplay: Int, desktopNumber: Int,
                globalIndex: Int, isCurrent: Bool, isFullscreen: Bool) {
        self.uuid = uuid; self.id = id; self.displayUUID = displayUUID; self.indexOnDisplay = indexOnDisplay
        self.desktopNumber = desktopNumber; self.globalIndex = globalIndex; self.isCurrent = isCurrent; self.isFullscreen = isFullscreen
    }
}

public struct LiveDisplay: Equatable, Codable, Sendable {
    public var uuid: String
    public var spaces: [LiveSpace]
    public var currentSpaceID: Int
    public init(uuid: String, spaces: [LiveSpace], currentSpaceID: Int) {
        self.uuid = uuid; self.spaces = spaces; self.currentSpaceID = currentSpaceID
    }
}

/// Space icon: emoji or SF Symbol.
public enum SpaceIcon: Codable, Equatable, Sendable {
    case none
    case emoji(String)
    case symbol(String)

    /// Parse user/CLI input: "sf:star.fill" or "star.fill"(if not emoji-like) → symbol; otherwise emoji; "" → none.
    public static func parse(_ s: String) -> SpaceIcon {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "none" { return .none }
        if t.hasPrefix("sf:") { return .symbol(String(t.dropFirst(3))) }
        if t.unicodeScalars.allSatisfy({ $0.isASCII }) { return .symbol(t) }
        return .emoji(t)
    }
    public var stringValue: String {
        switch self { case .none: return ""; case .emoji(let e): return e; case .symbol(let s): return "sf:" + s }
    }
    // Codable as plain string for readable JSON
    public init(from decoder: Decoder) throws { self = .parse(try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(stringValue) }
}

/// Persisted per-Space configuration (spaces.json). Keyed by CGS uuid; last-known position used for re-keying.
public struct SpaceRecord: Codable, Equatable, Sendable {
    public var uuid: String
    public var name: String
    public var colorHex: String
    public var icon: SpaceIcon
    public var layoutID: String?
    public var arrangeOnEnter: Bool
    public var hotkey: String?         // serialized Hotkey (phase 2)
    public var timeExcluded: Bool
    public var lastDisplayUUID: String
    public var lastIndexOnDisplay: Int
    public var lastSeen: Date

    public init(uuid: String, name: String = "", colorHex: String = "", icon: SpaceIcon = .none, layoutID: String? = nil,
                arrangeOnEnter: Bool = false, hotkey: String? = nil, timeExcluded: Bool = false,
                lastDisplayUUID: String = "", lastIndexOnDisplay: Int = 0, lastSeen: Date = Date()) {
        self.uuid = uuid; self.name = name; self.colorHex = colorHex; self.icon = icon; self.layoutID = layoutID
        self.arrangeOnEnter = arrangeOnEnter; self.hotkey = hotkey; self.timeExcluded = timeExcluded
        self.lastDisplayUUID = lastDisplayUUID; self.lastIndexOnDisplay = lastIndexOnDisplay; self.lastSeen = lastSeen
    }

    enum CodingKeys: String, CodingKey {
        case uuid, name, colorHex, icon, layoutID, arrangeOnEnter, hotkey, timeExcluded, lastDisplayUUID, lastIndexOnDisplay, lastSeen
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? ""
        icon = try c.decodeIfPresent(SpaceIcon.self, forKey: .icon) ?? .none
        layoutID = try c.decodeIfPresent(String.self, forKey: .layoutID)
        arrangeOnEnter = try c.decodeIfPresent(Bool.self, forKey: .arrangeOnEnter) ?? false
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
        timeExcluded = try c.decodeIfPresent(Bool.self, forKey: .timeExcluded) ?? false
        lastDisplayUUID = try c.decodeIfPresent(String.self, forKey: .lastDisplayUUID) ?? ""
        lastIndexOnDisplay = try c.decodeIfPresent(Int.self, forKey: .lastIndexOnDisplay) ?? 0
        lastSeen = try c.decodeIfPresent(Date.self, forKey: .lastSeen) ?? Date()
    }
}

public enum SpaceNaming {
    public static func displayName(_ rec: SpaceRecord?, _ live: LiveSpace) -> String {
        if let n = rec?.name, !n.isEmpty { return n }
        return live.isFullscreen ? "Fullscreen" : "Desktop \(live.desktopNumber)"
    }

    /// Default palette (assigned round-robin to new Spaces).
    public static let palette = ["#5E81F4", "#F45E8C", "#34C38F", "#F4A93B", "#A35EF4", "#3BC4F4", "#F4D23B", "#8C9AAE"]
}

/// Re-keys stored records to live spaces after macOS reassigns uuids (restart, display reconnect)
public enum SpaceIdentity {
    public struct Result: Equatable {
        public var records: [SpaceRecord]           // updated record set (rekeyed + positions refreshed + new defaults)
        public var rekeyed: [String: String]        // oldUUID → newUUID
        public var created: [String]                // uuids that got fresh default records
    }

    /// - Matching order: 1) exact uuid; 2) unmatched live ↔ unmatched stored with same (display, index);
    ///   3) unmatched live ↔ unmatched stored with same index whose display is no longer present.
    /// - Stored records with no live match are kept (a display may be disconnected) but untouched.
    public static func reconcile(stored: [SpaceRecord], live: [LiveSpace], now: Date = Date()) -> Result {
        var byUUID = Dictionary(stored.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        var rekeyed: [String: String] = [:]
        var created: [String] = []
        let liveUUIDs = Set(live.map(\.uuid))
        let liveDisplays = Set(live.map(\.displayUUID))
        var unmatchedLive = live.filter { byUUID[$0.uuid] == nil }
        var orphans = stored.filter { !liveUUIDs.contains($0.uuid) }

        func take(_ pred: (SpaceRecord, LiveSpace) -> Bool) {
            var still: [LiveSpace] = []
            for l in unmatchedLive {
                if let i = orphans.firstIndex(where: { pred($0, l) }) {
                    var r = orphans.remove(at: i)
                    byUUID.removeValue(forKey: r.uuid)
                    rekeyed[r.uuid] = l.uuid
                    r.uuid = l.uuid
                    byUUID[l.uuid] = r
                } else { still.append(l) }
            }
            unmatchedLive = still
        }
        take { $0.lastDisplayUUID == $1.displayUUID && $0.lastIndexOnDisplay == $1.indexOnDisplay }
        take { !liveDisplays.contains($0.lastDisplayUUID) && $0.lastIndexOnDisplay == $1.indexOnDisplay }

        var colorIdx = stored.count
        for l in unmatchedLive {
            var r = SpaceRecord(uuid: l.uuid)
            r.colorHex = SpaceNaming.palette[colorIdx % SpaceNaming.palette.count]; colorIdx += 1
            byUUID[l.uuid] = r
            created.append(l.uuid)
        }
        for l in live {
            byUUID[l.uuid]?.lastDisplayUUID = l.displayUUID
            byUUID[l.uuid]?.lastIndexOnDisplay = l.indexOnDisplay
            byUUID[l.uuid]?.lastSeen = now
        }
        // Stable order: live order first, then orphans by original order
        let order = live.map(\.uuid) + stored.map(\.uuid).filter { !liveUUIDs.contains($0) && byUUID[$0] != nil }
        var seen = Set<String>()
        let records = order.compactMap { u -> SpaceRecord? in
            guard !seen.contains(u), let r = byUUID[u] else { return nil }
            seen.insert(u); return r
        }
        return Result(records: records, rekeyed: rekeyed, created: created)
    }

    /// Builds LiveSpaces from raw CGS dictionaries (CGSCopyManagedDisplaySpaces output), displays ordered by `displayOrder`.
    public static func parse(cgs: [[String: Any]], displayOrder: [String]) -> [LiveDisplay] {
        var displays: [LiveDisplay] = cgs.compactMap { d in
            guard let duuid = d["Display Identifier"] as? String else { return nil }
            let current = ((d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.intValue ?? 0
            var desk = 0
            let spaces = (d["Spaces"] as? [[String: Any]] ?? []).enumerated().map { (i, s) -> LiveSpace in
                let id = (s["ManagedSpaceID"] as? NSNumber)?.intValue ?? (s["id64"] as? NSNumber)?.intValue ?? 0
                let type = (s["type"] as? NSNumber)?.intValue ?? 0
                let fs = type != 0
                if !fs { desk += 1 }
                return LiveSpace(uuid: (s["uuid"] as? String) ?? "", id: id, displayUUID: duuid, indexOnDisplay: i + 1,
                                 desktopNumber: fs ? 0 : desk, globalIndex: 0, isCurrent: id == current, isFullscreen: fs)
            }
            return LiveDisplay(uuid: duuid, spaces: spaces, currentSpaceID: current)
        }
        var cgsN = 0
        for di in displays.indices {
            for si in displays[di].spaces.indices where !displays[di].spaces[si].isFullscreen {
                cgsN += 1; displays[di].spaces[si].cgsDesktopNumber = cgsN
            }
        }
        displays.sort { (displayOrder.firstIndex(of: $0.uuid) ?? Int.max) < (displayOrder.firstIndex(of: $1.uuid) ?? Int.max) }
        var g = 0
        for di in displays.indices {
            for si in displays[di].spaces.indices where !displays[di].spaces[si].isFullscreen {
                g += 1; displays[di].spaces[si].globalIndex = g
            }
            // The main display's first space has an empty uuid in CGS on some macOS versions — synthesize a stable key.
            for si in displays[di].spaces.indices where displays[di].spaces[si].uuid.isEmpty {
                displays[di].spaces[si].uuid = "main-\(displays[di].spaces[si].id)"
            }
        }
        return displays
    }
}
