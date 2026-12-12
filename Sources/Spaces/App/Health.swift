import AppKit

/// Hardening: recover after wake / screen wake / display hot-plug, keep the event tap alive,
/// watch memory, and report health. Every recovery is logged and kept (last 50) for `health` and the soak.
final class Health {
    static let shared = Health()
    private(set) var recoveries: [[String: Any]] = []
    private(set) var tapRestarts = 0
    private var displayDebounce: DispatchWorkItem?
    private var watchdog: Timer?
    private var lastDisplays: [String] = []
    private var memWarned = false
    let startedAt = Date()
    static let memoryLimitMB = 150.0
    static let reliefAboveMB = 90.0
    private var lastRelief = Date.distantPast

    func start() {
        lastDisplays = SpaceManager.displayOrder()
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.recover("wake") }
        wc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.recover("screens-wake") }
        wc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.recover("session-active") }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.displayDebounce?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.recover("displays") }
            self.displayDebounce = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
        }
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        watchdog?.tolerance = 0.5
        registerCommands()
    }

    /// Periodic: event tap alive, memory under the limit.
    private func check() {
        if Permissions.accessibility && !EventTap.shared.isRunning {
            EventTap.shared.ensureRunning()
            tapRestarts += 1
            Log.warn("health: event tap was off — restarted")
        }
        var mb = Self.footprintMB
        // Big UI (Settings, first Quick Switcher/grid use) frees memory into malloc but not back to the OS.
        if mb > Self.reliefAboveMB, Date().timeIntervalSince(lastRelief) > 60 {
            lastRelief = Date(); Self.relieveMemory("footprint \(Int(mb)) MB"); mb = Self.footprintMB
        }
        if mb > Self.memoryLimitMB && !memWarned { memWarned = true; Log.warn("health: memory \(Int(mb)) MB > \(Int(Self.memoryLimitMB)) MB") }
    }

    /// Re-sync everything that depends on displays / Spaces / input after the system changed under us.
    func recover(_ reason: String) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let displays = SpaceManager.displayOrder()
        let changed = displays != lastDisplays
        lastDisplays = displays
        SpaceManager.shared.refresh(force: true)
        EventTap.shared.ensureRunning()
        if GridController.shared.isOpen, changed || reason == "wake" { GridController.shared.close("recover-\(reason)") }
        HoverStrip.shared.hide()
        StatusBarController.shared.refresh()
        NotificationCenter.default.post(name: .spacesChanged, object: nil)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let r: [String: Any] = ["reason": reason, "at": Date().timeIntervalSince1970, "displays": displays.count,
                                "displaysChanged": changed, "spaces": SpaceManager.shared.allSpaces.count, "ms": ms]
        recoveries.append(r); if recoveries.count > 50 { recoveries.removeFirst() }
        Log.info("health: recovered after \(reason) in \(Int(ms)) ms (displays \(displays.count)\(changed ? ", changed" : ""))")
    }

    /// Return free malloc pages to the OS (they stay dirty, and in the footprint, until memory pressure otherwise).
    @discardableResult
    static func relieveMemory(_ why: String) -> Int {
        let before = footprintMB
        let freed = malloc_zone_pressure_relief(nil, 0)
        Log.info("health: memory relief (\(why)) \(Int(before)) → \(Int(footprintMB)) MB, \(freed / 1_048_576) MB returned")
        return freed
    }

    static var rssMB: Double { Double(AppDelegate.residentMemory()) / 1_048_576 }
    /// The memory the §8 150 MB bar applies to (phys_footprint; RSS also counts shared framework pages — see STATUS Phase 12).
    static var footprintMB: Double { Double(AppDelegate.footprintMemory()) / 1_048_576 }

    /// Crash reports for this app written since `since`.
    static func crashReports(since: Date) -> [String] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return items.filter { u in
            let n = u.lastPathComponent
            guard n.hasPrefix("Spaces-") || n.hasPrefix("Spaces_") || n.hasPrefix("spacesctl") else { return false }
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d >= since
        }.map(\.lastPathComponent)
    }

    func state() -> [String: Any] {
        [
            "memoryMB": Self.footprintMB, "footprintMB": Self.footprintMB, "rssMB": Self.rssMB,
            "memoryMetric": "phys_footprint", "limitMB": Self.memoryLimitMB, "uptime": Date().timeIntervalSince(startedAt),
            "eventTap": EventTap.shared.isRunning, "tapRestarts": tapRestarts, "tapReenabled": EventTap.shared.reenabled,
            "accessibility": Permissions.accessibility, "displays": SpaceManager.displayOrder().count,
            "spaces": SpaceManager.shared.allSpaces.count, "recoveries": recoveries,
            "crashReports": Self.crashReports(since: Date().addingTimeInterval(-7 * 86_400)),
        ]
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("health", help: "health — memory, event tap, recoveries, recent crash reports") { _ in self.state() }
        ipc.register("health relieve", help: "health relieve — return free malloc pages to the OS, returns MB") { _ in
            Double(Self.relieveMemory("cli")) / 1_048_576
        }
        ipc.register("health simulate", help: "health simulate <wake|screens-wake|displays> — post the system notification") { a in
            switch try arg(a, 0, "event") {
            case "wake": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
            case "screens-wake": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
            case "displays": NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            default: throw IPCServer.CommandError("unknown event")
            }
            return true
        }
        ipc.register("eventtap disable", help: "eventtap disable — turn the tap off (tests: the watchdog must restart it)") { _ in
            EventTap.shared.disableForTest(); return EventTap.shared.isRunning
        }
    }
}
