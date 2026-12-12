import Foundation

/// Subsequence fuzzy matcher (Quick Switcher, window picker). Higher score = better; nil = no match.
/// Bonuses: exact/prefix match, word-start hits, contiguous runs; penalties: gaps, late first hit, length.
public enum FuzzySearch {
    public static func score(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        if q.isEmpty { return 0 }
        let c = Array(candidate.lowercased())
        let orig = Array(candidate).count == c.count ? Array(candidate) : c  // lowercasing can change length (e.g. İ)
        if c.isEmpty { return nil }
        let full = String(c), qs = String(q)
        if full == qs { return 10_000 }
        var s = 0
        if full.hasPrefix(qs) { s += 5_000 }
        else if let r = full.range(of: qs) {
            // substring bonus only when it starts a word ("My Code"), not mid-word ("Sandwich")
            let i = full.distance(from: full.startIndex, to: r.lowerBound)
            if !orig[i - 1].isLetter && !orig[i - 1].isNumber { s += 2_000 }
        }

        var qi = 0, prev = -2, firstHit = -1, run = 0
        for (i, ch) in c.enumerated() where qi < q.count {
            guard ch == q[qi] else { continue }
            if firstHit < 0 { firstHit = i }
            let wordStart = i == 0 || !orig[i - 1].isLetter && !orig[i - 1].isNumber || (orig[i].isUppercase && orig[i - 1].isLowercase)
            s += 10
            if wordStart { s += 60 }
            if i == prev + 1 { run += 1; s += 25 * run } else { run = 0; if prev >= 0 { s -= min(i - prev, 10) } }
            prev = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        s -= max(firstHit, 0) * 3
        s -= c.count
        return s
    }

    /// Filter + sort, stable for ties (keeps input order). Empty query returns all in order.
    public static func filter<T>(_ items: [T], query: String, key: (T) -> String) -> [T] {
        let t = query.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return items }
        return items.enumerated()
            .compactMap { (i, x) in score(t, key(x)).map { (i, x, $0) } }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
            .map(\.1)
    }
}
