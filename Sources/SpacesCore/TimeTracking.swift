import Foundation

/// One row of the time log. `enter` starts tracking a (Space, app) context; every other kind ends it.
public struct TimeEvent: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case enter, exit, idle, active, pause, resume, sleep, wake }
    public var ts: Double          // seconds since 1970
    public var space: String
    public var bundle: String
    public var kind: Kind
    public init(ts: Double, space: String = "", bundle: String = "", kind: Kind) {
        self.ts = ts; self.space = space; self.bundle = bundle; self.kind = kind
    }
}

/// A tracked interval in one Space with one frontmost app.
public struct TimeSession: Equatable, Sendable {
    public var start: Double, end: Double
    public var space: String, bundle: String
    public var duration: Double { max(0, end - start) }
    public init(start: Double, end: Double, space: String, bundle: String) {
        self.start = start; self.end = end; self.space = space; self.bundle = bundle
    }
}

public enum TimeMath {
    /// Sessions from an event log: each `enter` runs until the next event of any kind (or `now`).
    public static func sessions(_ events: [TimeEvent], now: Double, excluded: Set<String> = []) -> [TimeSession] {
        var out: [TimeSession] = []
        var open: TimeEvent?
        for e in events.sorted(by: { $0.ts < $1.ts }) {
            if let o = open, e.ts > o.ts { out.append(TimeSession(start: o.ts, end: e.ts, space: o.space, bundle: o.bundle)) }
            open = e.kind == .enter ? e : nil
        }
        if let o = open, now > o.ts { out.append(TimeSession(start: o.ts, end: now, space: o.space, bundle: o.bundle)) }
        return out.filter { !excluded.contains($0.space) }
    }

    /// Clip sessions to [from, to).
    public static func clip(_ s: [TimeSession], from: Double, to: Double) -> [TimeSession] {
        s.compactMap { x in
            let a = max(x.start, from), b = min(x.end, to)
            return b > a ? TimeSession(start: a, end: b, space: x.space, bundle: x.bundle) : nil
        }
    }

    /// Split sessions at local midnights so each piece belongs to one calendar day.
    public static func splitByDay(_ s: [TimeSession], calendar: Calendar) -> [TimeSession] {
        var out: [TimeSession] = []
        for x in s {
            var a = x.start
            while a < x.end {
                let next = calendar.startOfDay(for: Date(timeIntervalSince1970: a)).addingTimeInterval(86_400)
                let b = min(x.end, calendar.startOfDay(for: next).timeIntervalSince1970)   // DST-safe
                out.append(TimeSession(start: a, end: max(b, a), space: x.space, bundle: x.bundle))
                if b <= a { break }
                a = b
            }
        }
        return out
    }

    /// Totals per key, biggest first.
    public static func totals(_ s: [TimeSession], by key: (TimeSession) -> String) -> [(key: String, seconds: Double)] {
        var m: [String: Double] = [:]
        for x in s { m[key(x), default: 0] += x.duration }
        return m.map { (key: $0.key, seconds: $0.value) }.sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.key < $1.key }
    }

    /// Join back-to-back sessions with the same key (gap ≤ `gap` s) — history rows.
    public static func merged(_ s: [TimeSession], gap: Double = 1, sameApp: Bool = false) -> [TimeSession] {
        var out: [TimeSession] = []
        for x in s.sorted(by: { $0.start < $1.start }) {
            if var last = out.last, last.space == x.space, !sameApp || last.bundle == x.bundle, x.start - last.end <= gap {
                last.end = max(last.end, x.end)
                if sameApp == false && last.bundle != x.bundle { last.bundle = "" }   // several apps
                out[out.count - 1] = last
            } else { out.append(x) }
        }
        return out
    }

    /// The moment idling began, never before the last logged event (keeps the log ordered).
    public static func idleStart(now: Double, idleSeconds: Double, lastEvent: Double) -> Double {
        max(now - idleSeconds, lastEvent)
    }
}

public enum TimeFormat {
    /// "2h 05m", "45m", "30s".
    public static func short(_ secs: Double) -> String {
        let s = Int(secs.rounded())
        if s >= 3600 { return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60) }
        if s >= 60 { return "\(s / 60)m" }
        return "\(s)s"
    }
    /// "1:02:03".
    public static func clock(_ secs: Double) -> String {
        let s = Int(secs.rounded())
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// CSV export: `date,start,end,duration,space,app`, one row per session piece per day.
public enum TimeCSV {
    public static let header = "date,start,end,duration,space,app"

    public static func make(_ sessions: [TimeSession], spaceName: (String) -> String, appName: (String) -> String,
                            timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let day = fmt("yyyy-MM-dd", timeZone), clock = fmt("HH:mm:ss", timeZone)
        var lines = [header]
        for x in TimeMath.splitByDay(sessions.sorted { $0.start < $1.start }, calendar: cal) where x.duration >= 1 {   // sub-second blips are noise
            let a = Date(timeIntervalSince1970: x.start), b = Date(timeIntervalSince1970: x.end)
            // a piece that ends exactly at midnight prints 24:00:00, not 00:00:00
            let end = cal.startOfDay(for: b) == b && b > a ? "24:00:00" : clock.string(from: b)
            lines.append([day.string(from: a), clock.string(from: a), end, TimeFormat.clock(x.duration),
                          spaceName(x.space), appName(x.bundle)].map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func escape(_ f: String) -> String {
        guard f.contains(where: { ",\"\n\r".contains($0) }) else { return f }
        return "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func fmt(_ f: String, _ tz: TimeZone) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = tz; d.dateFormat = f; return d
    }
}
