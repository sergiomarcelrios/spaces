import Foundation

/// Smart arrange assignment. Pure + deterministic:
/// 1. a cell with an assigned app takes that app's frontmost window;
/// 2. learned placements (app → cell counts) come next, strongest first;
/// 3. the rest go front-to-back into the remaining cells, biggest cell first (frontmost/recent get the bigger cells);
/// pressing again (`cycle` k) rotates the non-assigned windows through their cells; extra windows stack, biggest first.
public enum SmartArrange {
    public struct Win: Equatable, Sendable {
        public let id: UInt32; public let bundle: String; public let rank: Int     // rank 0 = frontmost
        public init(id: UInt32, bundle: String, rank: Int) { self.id = id; self.bundle = bundle; self.rank = rank }
    }
    public struct Slot: Equatable, Sendable {
        public let id: String; public let number: Int; public let area: Double; public let app: String?
        public init(id: String, number: Int, area: Double, app: String?) { self.id = id; self.number = number; self.area = area; self.app = app }
    }
    /// bundle → "layoutID/cellID" → times the user put that app there
    public typealias Learned = [String: [String: Int]]
    public static func key(_ layoutID: String, _ cellID: String) -> String { "\(layoutID)/\(cellID)" }

    public struct Result: Equatable, Sendable {
        public var placement: [UInt32: String]     // window → cell id
        public var fixed: Set<UInt32>              // placed by app assignment
        public var stacked: Set<UInt32>            // more windows than cells
        public var cycleLength: Int
    }

    public static func arrange(slots: [Slot], windows: [Win], learned: Learned, layoutID: String, cycle k: Int = 0) -> Result {
        var placement: [UInt32: String] = [:]
        var fixed = Set<UInt32>()
        var freeWins = windows.sorted { $0.rank < $1.rank }
        let bySize = slots.sorted { $0.area != $1.area ? $0.area > $1.area : $0.number < $1.number }
        var freeSlots = bySize

        // 1. assigned apps
        for s in slots.sorted(by: { $0.number < $1.number }) {
            guard let app = s.app, let i = freeWins.firstIndex(where: { $0.bundle == app }) else { continue }
            placement[freeWins[i].id] = s.id; fixed.insert(freeWins[i].id)
            freeWins.remove(at: i); freeSlots.removeAll { $0.id == s.id }
        }

        // 2. learned preferences (strongest first; ties: front window, then bigger cell)
        var base: [(UInt32, String)] = []
        var pairs: [(w: Win, s: Slot, n: Int)] = []
        for w in freeWins { for s in freeSlots { if let n = learned[w.bundle]?[key(layoutID, s.id)], n > 0 { pairs.append((w, s, n)) } } }
        pairs.sort { a, b in
            if a.n != b.n { return a.n > b.n }
            if a.w.rank != b.w.rank { return a.w.rank < b.w.rank }
            return (bySize.firstIndex(of: a.s) ?? 0) < (bySize.firstIndex(of: b.s) ?? 0)
        }
        for p in pairs where freeWins.contains(p.w) && freeSlots.contains(p.s) {
            base.append((p.w.id, p.s.id))
            freeWins.removeAll { $0 == p.w }; freeSlots.removeAll { $0 == p.s }
        }

        // 3. front-to-back into the biggest remaining cells
        while !freeWins.isEmpty && !freeSlots.isEmpty {
            base.append((freeWins.removeFirst().id, freeSlots.removeFirst().id))
        }

        // cycle: rotate the non-fixed windows through their cells (windows in front-to-back order)
        let rankOf = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0.rank) })
        let ordered = base.sorted { (rankOf[$0.0] ?? 0) < (rankOf[$1.0] ?? 0) }
        let n = ordered.count
        for (i, pair) in ordered.enumerated() { placement[pair.0] = ordered[(i + (n > 0 ? k % n : 0)) % max(n, 1)].1 }

        // 4. extra windows stack into cells, biggest first
        var stacked = Set<UInt32>()
        for (i, w) in freeWins.enumerated() where !bySize.isEmpty {
            placement[w.id] = bySize[i % bySize.count].id; stacked.insert(w.id)
        }
        return Result(placement: placement, fixed: fixed, stacked: stacked, cycleLength: max(n, 1))
    }

    /// Best cell for a single window ("Arrange current window"): its assigned cell, else the most learned, else the
    /// biggest cell not occupied, else the biggest cell.
    public static func bestSlot(for w: Win, slots: [Slot], occupied: Set<String>, learned: Learned, layoutID: String) -> String? {
        if let s = slots.sorted(by: { $0.number < $1.number }).first(where: { $0.app == w.bundle }) { return s.id }
        if let m = learned[w.bundle], let best = slots.compactMap({ s in m[key(layoutID, s.id)].map { (s, $0) } }).max(by: { $0.1 < $1.1 }) { return best.0.id }
        let bySize = slots.sorted { $0.area != $1.area ? $0.area > $1.area : $0.number < $1.number }
        return (bySize.first { !occupied.contains($0.id) } ?? bySize.first)?.id
    }
}
