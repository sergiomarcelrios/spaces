import Testing
import Foundation
@testable import SpacesCore

@Suite struct TimeTrackingTests {
    let utc = TimeZone(identifier: "UTC")!
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = utc; return c }

    @Test func sessionsFromEvents() {
        let ev: [TimeEvent] = [
            .init(ts: 100, space: "A", bundle: "x", kind: .enter),
            .init(ts: 160, space: "A", bundle: "y", kind: .enter),     // app change
            .init(ts: 200, space: "B", bundle: "y", kind: .enter),     // space change
            .init(ts: 260, kind: .idle),                               // idle ends it
            .init(ts: 400, kind: .active),
            .init(ts: 400, space: "B", bundle: "y", kind: .enter),
            .init(ts: 450, kind: .pause),
            .init(ts: 500, kind: .resume),
            .init(ts: 500, space: "C", bundle: "z", kind: .enter),
        ]
        let s = TimeMath.sessions(ev, now: 530)
        #expect(s.map { [$0.start, $0.end] } == [[100, 160], [160, 200], [200, 260], [400, 450], [500, 530]])
        #expect(s.map(\.space) == ["A", "A", "B", "B", "C"])
        let t = TimeMath.totals(s, by: \.space)
        #expect(t.map(\.key) == ["B", "A", "C"] && t.map(\.seconds) == [110, 100, 30])
        #expect(TimeMath.sessions(ev, now: 530, excluded: ["B"]).map(\.space) == ["A", "A", "C"])
        #expect(TimeMath.totals(s, by: \.bundle).first! == (key: "y", seconds: 150))
    }

    @Test func clipAndSplitAtMidnight() {
        let day = 86_400.0
        let s = [TimeSession(start: day - 600, end: day + 300, space: "A", bundle: "x")]
        let parts = TimeMath.splitByDay(s, calendar: cal)
        #expect(parts.map { [$0.start, $0.end] } == [[day - 600, day], [day, day + 300]])
        #expect(TimeMath.clip(s, from: day, to: 2 * day).map(\.duration) == [300])
        #expect(TimeMath.clip(s, from: 2 * day, to: 3 * day).isEmpty)
    }

    @Test func mergedHistory() {
        let s = [TimeSession(start: 0, end: 10, space: "A", bundle: "x"), TimeSession(start: 10, end: 20, space: "A", bundle: "y"),
                 TimeSession(start: 20, end: 30, space: "B", bundle: "y"), TimeSession(start: 40, end: 50, space: "B", bundle: "y")]
        let m = TimeMath.merged(s)
        #expect(m.map { [$0.start, $0.end] } == [[0, 20], [20, 30], [40, 50]] && m[0].bundle == "")
        #expect(TimeMath.merged(s, gap: 15, sameApp: true).count == 3)
    }

    @Test func idleStartNeverBeforeLastEvent() {
        #expect(TimeMath.idleStart(now: 1000, idleSeconds: 300, lastEvent: 600) == 700)
        #expect(TimeMath.idleStart(now: 1000, idleSeconds: 300, lastEvent: 900) == 900)
    }

    @Test func formats() {
        #expect(TimeFormat.short(7500) == "2h 05m" && TimeFormat.short(2700) == "45m" && TimeFormat.short(30) == "30s")
        #expect(TimeFormat.clock(3723) == "1:02:03")
    }

    @Test func csv() {
        let day = 86_400.0
        let s = [TimeSession(start: day - 60, end: day + 90, space: "S1", bundle: "com.x"),
                 TimeSession(start: day + 3600, end: day + 3600 + 5, space: "S2", bundle: "com.y")]
        let out = TimeCSV.make(s, spaceName: { $0 == "S1" ? "Work, deep" : "Say \"hi\"" }, appName: { $0 == "com.x" ? "Xcode" : "Y" }, timeZone: utc)
        let want = ["date,start,end,duration,space,app",
                    "1970-01-01,23:59:00,24:00:00,0:01:00,\"Work, deep\",Xcode",
                    "1970-01-02,00:00:00,00:01:30,0:01:30,\"Work, deep\",Xcode",
                    "1970-01-02,01:00:00,01:00:05,0:00:05,\"Say \"\"hi\"\"\",Y"].joined(separator: "\n") + "\n"
        #expect(out == want)
    }
}
