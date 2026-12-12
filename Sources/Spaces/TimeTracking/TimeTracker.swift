import AppKit
import SwiftUI
import SpacesCore

/// Automatic time tracking: follows the Space of the focused window (any display) and the frontmost
/// app; idle (default 5 min, sampled every 10 s), sleep, screen lock and pause stop the clock. Excluded Spaces aren't logged.
final class TimeTracker {
    static let shared = TimeTracker()
    static let sampleInterval: TimeInterval = 10

    private(set) var store = TimeStore(url: Paths.file("time.sqlite"))
    private(set) var current: (space: String, bundle: String, since: Double)?
    private(set) var idle = false, asleep = false, locked = false
    private var timer: Timer?
    /// Tests: pretend the user has been idle this many seconds.
    var idleOverride: Double?
    private var nameCache: [String: String] = [:]

    var paused: Bool { Settings.current.timeTrackingPaused }
    var tracking: Bool { !paused && !idle && !asleep && !locked }
    var threshold: Double { max(10, Settings.current.idleThresholdMinutes * 60) }

    func start() {
        recoverCrash()
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.updateSoon() }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(true) }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(true) }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(false) }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.setAsleep(false) }
        let dn = DistributedNotificationCenter.default()
        dn.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(true) }
        dn.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(false) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stop(.exit)
        }
        NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) { [weak self] _ in self?.updateSoon() }
        NotificationCenter.default.addObserver(forName: .spacesChanged, object: nil, queue: .main) { [weak self] _ in self?.updateSoon() }
        SpaceManager.shared.onCurrentChange.append { [weak self] _ in DispatchQueue.main.async { self?.updateSoon() } }
        timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in self?.sample() }
        StatusMenu.actionSections.append { [weak self] m in self?.menu(m) }
        SettingsTabs.views[.time] = { AnyView(TimeSettingsView()) }
        registerCommands()
        update()
    }

    // MARK: state machine

    private func log(_ kind: TimeEvent.Kind, ts: Double = Date().timeIntervalSince1970, space: String = "", bundle: String = "") {
        let lastTS = store.last().first?.ts ?? 0
        store.append(TimeEvent(ts: max(ts, lastTS), space: space, bundle: bundle, kind: kind))
    }

    /// (Space of the focused window's display, frontmost app), or nil if that Space is excluded.
    func context() -> (space: String, bundle: String)? {
        if Demo.on { return nil }  // demo mode never records what you're doing
        let d = SmartArranger.shared.activeDisplay()
        guard let s = SpaceManager.shared.current(onDisplay: d) ?? SpaceManager.shared.currentSpace else { return nil }
        if SpaceManager.shared.record(s.uuid)?.timeExcluded == true { return nil }
        return (s.uuid, NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
    }

    /// Notification-driven updates are coalesced (one AX look-up 0.2 s after a burst) so a Space switch's
    /// notifications don't each block the main thread mid-animation.
    private var pendingUpdate: DispatchWorkItem?
    func updateSoon() {
        guard pendingUpdate == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.pendingUpdate = nil; self?.update() }
        pendingUpdate = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
    }

    /// Re-evaluate what's being tracked; logs `enter` on a new context, `endKind` when tracking stops.
    func update(endKind: TimeEvent.Kind = .exit) {
        let ctx = tracking ? context() : nil
        if let c = ctx, let cur = current, cur.space == c.space, cur.bundle == c.bundle { return }
        let now = Date().timeIntervalSince1970
        if let c = ctx {
            log(.enter, ts: now, space: c.space, bundle: c.bundle)
            current = (c.space, c.bundle, now)
        } else if current != nil {
            log(endKind, ts: now)
            current = nil
        }
        NotificationCenter.default.post(name: .timeChanged, object: nil)
    }

    private func stop(_ kind: TimeEvent.Kind, at ts: Double = Date().timeIntervalSince1970) {
        if current != nil || kind != .exit { log(kind, ts: ts) }
        current = nil
        NotificationCenter.default.post(name: .timeChanged, object: nil)
    }

    func pause() {
        guard !paused else { return }
        stop(.pause)
        Settings.current.timeTrackingPaused = true
        StatusBarController.shared.refresh()
    }

    func resume() {
        guard paused else { return }
        log(.resume)
        Settings.current.timeTrackingPaused = false
        update()
        StatusBarController.shared.refresh()
    }

    private func setAsleep(_ v: Bool) {
        guard asleep != v else { return }
        if v { stop(.sleep); asleep = true } else { asleep = false; log(.wake); update() }
    }

    private func setLocked(_ v: Bool) {
        guard locked != v else { return }
        if v { stop(.sleep); locked = true } else { locked = false; log(.wake); update() }
    }

    var idleSeconds: Double {
        idleOverride ?? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Every 10 s: heartbeat, idle check, and catch focus moving to another display without an app switch.
    func sample() {
        if Demo.on { return }
        let now = Date().timeIntervalSince1970
        store.setMeta("heartbeat", String(now))
        let secs = idleSeconds
        if !idle, secs >= threshold {
            let from = TimeMath.idleStart(now: now, idleSeconds: secs, lastEvent: store.last().first?.ts ?? 0)
            if current != nil { stop(.idle, at: from) } else { log(.idle, ts: from) }
            idle = true
            Log.info("time: idle since \(Int(secs)) s")
        } else if idle, secs < threshold {
            idle = false
            log(.active)
            update()
        } else {
            update()
        }
    }

    /// After a crash/kill the last session has no end: close it at the last heartbeat.
    private func recoverCrash() {
        guard let last = store.last().first, last.kind == .enter,
              let hb = store.meta("heartbeat").flatMap(Double.init), hb > last.ts else { return }
        store.append(TimeEvent(ts: hb, kind: .exit))
        Log.info("time: closed an unfinished session at the last heartbeat")
    }

    /// Tests: switch to another database (and back with nil).
    func use(db path: String?) {
        stop(.exit)
        store = TimeStore(url: path.map { URL(fileURLWithPath: $0) } ?? Paths.file("time.sqlite"))
        update()
    }

    // MARK: queries

    enum Range: String, CaseIterable { case today, yesterday, week, all
        var label: String { switch self { case .today: "Today"; case .yesterday: "Yesterday"; case .week: "This Week"; case .all: "All Time" } }
    }

    func interval(_ r: Range, now: Date = Date()) -> (Double, Double) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now).timeIntervalSince1970
        switch r {
        case .today: return (today, now.timeIntervalSince1970 + 1)
        case .yesterday: return (cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!.timeIntervalSince1970, today)
        case .week: return ((cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now).timeIntervalSince1970, now.timeIntervalSince1970 + 1)
        case .all: return (0, now.timeIntervalSince1970 + 1)
        }
    }

    func sessions(from: Double, to: Double) -> [TimeSession] {
        let now = Date().timeIntervalSince1970
        return TimeMath.clip(TimeMath.sessions(store.events(from: from, to: to), now: min(now, to)), from: from, to: to)
    }
    func sessions(_ r: Range) -> [TimeSession] { let (a, b) = interval(r); return sessions(from: a, to: b) }

    func spaceName(_ uuid: String) -> String {
        if uuid.isEmpty { return "—" }
        let sm = SpaceManager.shared
        if let s = sm.space(uuid: uuid) { return sm.name(for: s) }
        if let n = sm.record(uuid)?.name, !n.isEmpty { return n }
        return "Removed Space"
    }

    func appName(_ bundle: String) -> String {
        if bundle.isEmpty { return "—" }
        if let n = nameCache[bundle] { return n }
        let n = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName ?? AutomationManager.appName(bundle)
        nameCache[bundle] = n; return n
    }

    func report(_ s: [TimeSession]) -> [String: Any] {
        ["total": s.reduce(0) { $0 + $1.duration },
         "spaces": TimeMath.totals(s, by: \.space).map { ["space": $0.key, "name": spaceName($0.key), "seconds": $0.seconds] as [String: Any] },
         "apps": TimeMath.totals(s, by: \.bundle).map { ["bundle": $0.key, "name": appName($0.key), "seconds": $0.seconds] as [String: Any] }]
    }

    @discardableResult
    func export(_ r: Range, to url: URL) throws -> Int {
        let s = sessions(r)
        let csv = TimeCSV.make(s, spaceName: spaceName, appName: appName)
        try csv.write(to: url, atomically: true, encoding: .utf8)
        return csv.split(separator: "\n").count - 1
    }

    func exportWithPanel(_ r: Range) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"
        p.nameFieldStringValue = "Spaces time \(r.label.lowercased()) \(day.string(from: Date())).csv"
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try export(r, to: u); NSWorkspace.shared.activateFileViewerSelecting([u]) }
        catch { let a = NSAlert(error: error); a.runModal() }
    }

    var statusLine: String {
        if paused { return "Paused" }
        if asleep || locked { return "Asleep" }
        if idle { return "Idle" }
        guard let c = current else { return "Not tracking (excluded Space)" }
        return "\(spaceName(c.space)) · \(appName(c.bundle)) · \(TimeFormat.short(Date().timeIntervalSince1970 - c.since))"
    }

    // MARK: menu

    private func menu(_ m: NSMenu) {
        let sb = StatusBarController.shared
        let s = sessions(.today)
        let total = s.reduce(0) { $0 + $1.duration }
        if m.items.last?.isSeparatorItem == false, !m.items.isEmpty { m.addItem(.separator()) }
        let root = NSMenuItem(title: "Time Today: \(TimeFormat.short(total))\(paused ? " (paused)" : "")", action: nil, keyEquivalent: "")
        root.identifier = NSUserInterfaceItemIdentifier("time-tracking")
        let sub = NSMenu()
        let state = NSMenuItem(title: statusLine, action: nil, keyEquivalent: ""); state.isEnabled = false; sub.addItem(state)
        sub.addItem(.separator())
        let sp = TimeMath.totals(s, by: \.space)
        let h1 = NSMenuItem(title: sp.isEmpty ? "Nothing tracked yet today" : "Spaces", action: nil, keyEquivalent: ""); h1.isEnabled = false; sub.addItem(h1)
        for t in sp.prefix(6) {
            let mi = ClosureMenuItem(title: "\(spaceName(t.key))\t\(TimeFormat.short(t.seconds))") { SettingsWindow.show(tab: .time) }
            mi.image = SpaceVisuals.badge("", color: SpaceVisuals.color(SpaceManager.shared.record(t.key)))
            mi.attributedTitle = Self.tabbed(spaceName(t.key), TimeFormat.short(t.seconds))
            sub.addItem(mi)
        }
        let ap = TimeMath.totals(s, by: \.bundle)
        if !ap.isEmpty {
            sub.addItem(.separator())
            let h2 = NSMenuItem(title: "Apps", action: nil, keyEquivalent: ""); h2.isEnabled = false; sub.addItem(h2)
            for t in ap.prefix(5) {
                let mi = ClosureMenuItem(title: "\(appName(t.key))\t\(TimeFormat.short(t.seconds))") { SettingsWindow.show(tab: .time) }
                mi.attributedTitle = Self.tabbed(appName(t.key), TimeFormat.short(t.seconds))
                if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t.key) {
                    let img = NSWorkspace.shared.icon(forFile: u.path); img.size = NSSize(width: 16, height: 16); mi.image = img
                }
                sub.addItem(mi)
            }
        }
        sub.addItem(.separator())
        sb.addItem(sub, paused ? "Resume Tracking" : "Pause Tracking", mods: []) { [weak self] in
            guard let self else { return }
            self.paused ? self.resume() : self.pause()
        }
        let ex = NSMenuItem(title: "Export CSV", action: nil, keyEquivalent: "")
        let exSub = NSMenu()
        for r in Range.allCases { sb.addItem(exSub, "\(r.label)…", mods: []) { [weak self] in self?.exportWithPanel(r) } }
        ex.submenu = exSub; sub.addItem(ex)
        sb.addItem(sub, "Time Settings…", mods: []) { SettingsWindow.show(tab: .time) }
        root.submenu = sub
        m.addItem(root)
    }

    static func tabbed(_ a: String, _ b: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle(); p.tabStops = [NSTextTab(textAlignment: .right, location: 230)]
        let s = NSMutableAttributedString(string: "\(a)\t", attributes: [.paragraphStyle: p, .font: NSFont.menuFont(ofSize: 0)])
        s.append(NSAttributedString(string: b, attributes: [.paragraphStyle: p, .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
                                                          .foregroundColor: NSColor.secondaryLabelColor]))
        return s
    }

    // MARK: CLI

    private func registerCommands() {
        let ipc = IPCServer.shared
        func range(_ a: [String], _ i: Int) throws -> (Double, Double) {
            guard i < a.count else { return interval(.today) }
            if let r = Range(rawValue: a[i]) { return interval(r) }
            guard let f = Double(a[i]), let t = Double(a[safe: i + 1] ?? "") else { throw IPCServer.CommandError("range: today|yesterday|week|all|<from-ts> <to-ts>") }
            return (f, t)
        }
        func sdict(_ x: TimeSession) -> [String: Any] {
            ["start": x.start, "end": x.end, "seconds": x.duration, "space": x.space, "spaceName": spaceName(x.space), "bundle": x.bundle, "app": appName(x.bundle)]
        }
        ipc.register("time state", help: "time state — tracking / paused / idle / current context") { _ in
            var d: [String: Any] = ["tracking": self.tracking, "paused": self.paused, "idle": self.idle, "asleep": self.asleep || self.locked,
                                    "threshold": self.threshold, "db": self.store.url.path, "events": self.store.count, "status": self.statusLine]
            d["current"] = self.current.map { ["space": $0.space, "bundle": $0.bundle, "since": $0.since] as [String: Any] } ?? NSNull()
            return d
        }
        ipc.register("time report", help: "time report [today|yesterday|week|all|<from> <to>] — totals per Space and app") { a in
            let (f, t) = try range(a, 0); return self.report(self.sessions(from: f, to: t))
        }
        ipc.register("time sessions", help: "time sessions [range…] [merged] — tracked intervals") { a in
            let (f, t) = try range(a.filter { $0 != "merged" }, 0)
            var s = self.sessions(from: f, to: t)
            if a.contains("merged") { s = TimeMath.merged(s) }
            return s.map(sdict)
        }
        ipc.register("time events", help: "time events [n] — last events") { a in
            self.store.last(Int(a.first ?? "") ?? 20).map { ["ts": $0.ts, "kind": $0.kind.rawValue, "space": $0.space, "bundle": $0.bundle] as [String: Any] }
        }
        ipc.register("time pause") { _ in self.pause(); return self.paused }
        ipc.register("time resume") { _ in self.resume(); return self.paused }
        ipc.register("time export", help: "time export <path> [today|yesterday|week|all] — CSV, returns row count") { a in
            let p = (try arg(a, 0, "path") as NSString).expandingTildeInPath
            let r = Range(rawValue: a[safe: 1] ?? "today") ?? .today
            return ["rows": try self.export(r, to: URL(fileURLWithPath: p)), "path": p] as [String: Any]
        }
        ipc.register("time sample", help: "time sample — run the 10 s sampler now") { _ in self.sample(); return self.statusLine }
        ipc.register("time idle-override", help: "time idle-override <seconds|off> — tests") { a in
            let v = try arg(a, 0, "seconds"); self.idleOverride = v == "off" ? nil : Double(v); return self.idleOverride ?? -1
        }
        ipc.register("time simulate", help: "time simulate <sleep|wake|lock|unlock> — tests") { a in
            switch try arg(a, 0, "what") {
            case "sleep": self.setAsleep(true); case "wake": self.setAsleep(false)
            case "lock": self.setLocked(true); case "unlock": self.setLocked(false)
            default: throw IPCServer.CommandError("sleep|wake|lock|unlock")
            }
            return self.statusLine
        }
        ipc.register("time db", help: "time db <path|default> — tests: use another database") { a in
            let v = try arg(a, 0, "path"); self.use(db: v == "default" ? nil : (v as NSString).expandingTildeInPath); return self.store.url.path
        }
        ipc.register("time recover", help: "time recover — tests: re-run crash recovery (closes an open session at the heartbeat)") { _ in
            self.current = nil; self.recoverCrash(); return self.store.last(2).map(\.kind.rawValue)
        }
        ipc.register("time inject", help: "time inject <ts|-secondsAgo> <kind> [space] [bundle] — tests: append a raw event") { a in
            let t = try arg(a, 0, "ts"); let now = Date().timeIntervalSince1970
            guard let v = Double(t), let k = TimeEvent.Kind(rawValue: try arg(a, 1, "kind")) else { throw IPCServer.CommandError("bad ts/kind") }
            let space = a[safe: 2].flatMap { SpaceManager.shared.resolve($0)?.uuid ?? $0 } ?? ""
            self.store.append(TimeEvent(ts: v < 0 ? now + v : v, space: space, bundle: a[safe: 3] ?? "", kind: k))
            NotificationCenter.default.post(name: .timeChanged, object: nil)
            return self.store.count
        }
        ipc.register("menubar open", help: "menubar open — open the dropdown (returns at once; tests/screenshots)") { _ in
            DispatchQueue.main.async { StatusBarController.shared.item.button?.performClick(nil) }
            return true
        }
        ipc.register("time heartbeat", help: "time heartbeat [ts] — show / set (tests)") { a in
            if let v = a.first { self.store.setMeta("heartbeat", v) }
            return self.store.meta("heartbeat") ?? ""
        }
    }
}

extension Notification.Name {
    static let timeChanged = Notification.Name("spaces.timeChanged")
}
