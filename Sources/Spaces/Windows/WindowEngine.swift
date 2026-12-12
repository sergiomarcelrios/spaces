import AppKit
import ApplicationServices
import SpacesCore

/// AX window move/resize + Rectangle-parity snap shortcuts.
/// Move/resize follows Rectangle (rxhanson, MIT): disable AXEnhancedUserInterface while resizing, set size → position → size,
/// then re-anchor to the snapped edges when the app clamps the size (min size, Terminal's character-cell steps).
final class WindowEngine {
    static let shared = WindowEngine()

    struct Placement { let action: SnapAction; let step: Int; let rect: CGRect }
    private var history: [CGWindowID: Placement] = [:]
    private(set) var lastAction: SnapAction?
    private(set) var last: [String: Any] = [:]

    // MARK: - AX lookup

    /// Focused window of the frontmost app (ignoring our own panels).
    func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return frontmostOtherWindow() }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        if let w: AXUIElement = AX.attr(ax, kAXFocusedWindowAttribute), isMovable(w) { return w }
        if let w: AXUIElement = AX.attr(ax, kAXMainWindowAttribute), isMovable(w) { return w }
        return nil
    }

    /// When Spaces itself is frontmost (e.g. Settings open): topmost normal window of another app on screen.
    private func frontmostOtherWindow() -> AXUIElement? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), let wid = w[kCGWindowNumber as String] as? Int else { continue }
            if let e = element(for: CGWindowID(wid), pid: pid) { return e }
        }
        return nil
    }

    func element(for wid: CGWindowID, pid: pid_t? = nil) -> AXUIElement? {
        guard let pid = pid ?? SpaceMover.ownerPID(wid) else { return nil }
        let ax = AXUIElementCreateApplication(pid)
        let wins: [AXUIElement] = AX.attr(ax, kAXWindowsAttribute) ?? []
        return wins.first { PrivateAPI.windowID(of: $0) == wid }
    }

    private func isMovable(_ w: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(w, kAXPositionAttribute as CFString, &settable)
        return settable.boolValue && AX.role(w) == kAXWindowRole as String
    }

    // MARK: - Geometry

    /// Visible frame (menu bar and Dock excluded) of `screen`, top-left (AX) coordinates.
    static func visibleFrame(_ screen: NSScreen) -> CGRect { CGGeo.toCG(screen.visibleFrame) }

    /// Screen that holds most of `r` (AX coords).
    static func screen(for r: CGRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            CGGeo.toCG(a.frame).intersection(r).area < CGGeo.toCG(b.frame).intersection(r).area
        }.flatMap { CGGeo.toCG($0.frame).intersects(r) ? $0 : CGGeo.screen(at: CGPoint(x: r.midX, y: r.midY)) ?? NSScreen.main }
    }

    /// Displays ordered left → right, then top → bottom (Rectangle's next/previous display order).
    static var orderedScreens: [NSScreen] {
        NSScreen.screens.sorted { a, b in
            let fa = CGGeo.toCG(a.frame), fb = CGGeo.toCG(b.frame)
            return fa.minX != fb.minX ? fa.minX < fb.minX : fa.minY < fb.minY
        }
    }

    // MARK: - Move / resize

    @discardableResult
    func setFrame(_ w: AXUIElement, _ target: CGRect, in vf: CGRect? = nil) -> CGRect? {
        var pid: pid_t = 0
        AXUIElementGetPid(w, &pid)
        let app = AXUIElementCreateApplication(pid)
        let enhanced: Bool = AX.attr(app, "AXEnhancedUserInterface") ?? false
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }

        setSize(w, target.size)
        setPosition(w, target.origin)
        setSize(w, target.size)
        guard let actual = AX.frame(w) else { return nil }
        // App clamped the size: keep the window glued to the edges it was snapped to.
        if let vf, !SnapMath.close(actual, target, tolerance: 2) {
            let p = SnapMath.anchor(actual: actual.size, target: target, in: vf)
            if abs(p.x - actual.minX) > 1 || abs(p.y - actual.minY) > 1 { setPosition(w, p) }
        }
        return AX.frame(w)
    }

    private func setSize(_ w: AXUIElement, _ s: CGSize) {
        var v = s
        if let val = AXValueCreate(.cgSize, &v) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, val) }
    }

    private func setPosition(_ w: AXUIElement, _ p: CGPoint) {
        var v = p
        if let val = AXValueCreate(.cgPoint, &v) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, val) }
    }

    // MARK: - Snap

    @discardableResult
    func snap(_ action: SnapAction, window: AXUIElement? = nil, screen: NSScreen? = nil, cycle: Bool = true) -> [String: Any] {
        guard let w = window ?? focusedWindow(), let cur = AX.frame(w) else { return fail("no window") }
        let wid = PrivateAPI.windowID(of: w) ?? 0
        guard let scr = screen ?? Self.screen(for: cur) else { return fail("no screen") }
        let vf = Self.visibleFrame(scr)
        let prev = history[wid].map { (action: $0.action, step: $0.step, rect: $0.rect) }
        let step = cycle ? SnapMath.nextStep(previous: prev, action: action, current: cur) : 0
        let target = SnapMath.rect(action, step: step, in: vf)
        let got = setFrame(w, target, in: vf) ?? .zero
        history[wid] = Placement(action: action, step: step, rect: got)
        lastAction = action
        last = ["action": action.rawValue, "step": step, "wid": Int(wid), "target": rectDict(target), "frame": rectDict(got),
                "screen": scr.displayUUID ?? "", "ok": SnapMath.close(got, target, tolerance: 40)]
        Log.info("snap: \(action.rawValue) step \(step) wid \(wid) → \(got)")
        return last
    }

    func repeatLast() -> [String: Any] {
        guard let a = lastAction else { return fail("nothing to repeat") }
        return snap(a)
    }

    /// Move the window to the next/previous display, keeping its relative placement (snapped windows stay snapped).
    @discardableResult
    func moveToDisplay(offset: Int, window: AXUIElement? = nil) -> [String: Any] {
        guard let w = window ?? focusedWindow(), let cur = AX.frame(w) else { return fail("no window") }
        let screens = Self.orderedScreens
        guard screens.count > 1, let src = Self.screen(for: cur), let i = screens.firstIndex(of: src) else { return fail("single display") }
        let dst = screens[(i + offset + screens.count) % screens.count]
        let wid = PrivateAPI.windowID(of: w) ?? 0
        let a = Self.visibleFrame(src), b = Self.visibleFrame(dst)
        let target: CGRect
        if let h = history[wid], SnapMath.close(h.rect, cur, tolerance: 30) {
            target = SnapMath.rect(h.action, step: h.step, in: b)     // re-snap on the new display
        } else {
            target = SnapMath.translate(cur, from: a, to: b)
        }
        let got = setFrame(w, target, in: b) ?? .zero
        if let h = history[wid] { history[wid] = Placement(action: h.action, step: h.step, rect: got) }
        last = ["action": offset > 0 ? "nextDisplay" : "previousDisplay", "wid": Int(wid), "from": src.displayUUID ?? "",
                "to": dst.displayUUID ?? "", "target": rectDict(target), "frame": rectDict(got), "ok": b.intersects(got)]
        Log.info("display: wid \(wid) \(src.displayUUID ?? "?") → \(dst.displayUUID ?? "?")")
        return last
    }

    private func fail(_ why: String) -> [String: Any] { last = ["ok": false, "error": why]; return last }

    // MARK: - Conflicts

    /// Other window managers whose default shortcuts overlap ours: both apps would move the window on the same keypress.
    static let knownManagers: [String: String] = [
        "com.crowdcafe.windowmagnet": "Magnet", "com.knollsoft.Rectangle": "Rectangle", "com.knollsoft.Hookshot": "Hookshot",
        "com.manytricks.Moom": "Moom", "com.divisiblebyzero.Spectacle": "Spectacle", "com.hegenberg.BetterSnapTool": "BetterSnapTool",
    ]
    static var conflictingApps: [String] {
        if Demo.on { return [] }
        return NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier.flatMap { knownManagers[$0] } }.sorted()
    }

    // MARK: - Wiring

    func start() {
        let map: [(ShortcutName, SnapAction)] = [
            (.leftHalf, .leftHalf), (.rightHalf, .rightHalf), (.topHalf, .topHalf), (.bottomHalf, .bottomHalf),
            (.topLeft, .topLeft), (.topRight, .topRight), (.bottomLeft, .bottomLeft), (.bottomRight, .bottomRight),
            (.firstThird, .firstThird), (.centerThird, .centerThird), (.lastThird, .lastThird), (.center, .center), (.maximize, .maximize),
        ]
        for (n, a) in map { Shortcuts.bind(n) { [weak self] in self?.snap(a) } }
        Shortcuts.bind(.repeatLast) { [weak self] in _ = self?.repeatLast() }
        Shortcuts.bind(.nextDisplay) { [weak self] in self?.moveToDisplay(offset: 1) }
        Shortcuts.bind(.previousDisplay) { [weak self] in self?.moveToDisplay(offset: -1) }

        let ipc = IPCServer.shared
        ipc.register("window focused", help: "focused window id + frame") { _ in
            guard let w = self.focusedWindow() else { return ["wid": 0] }
            return ["wid": Int(PrivateAPI.windowID(of: w) ?? 0), "frame": self.rectDict(AX.frame(w) ?? .zero), "title": AX.title(w)]
        }
        ipc.register("window frame", help: "window frame <wid> — AX frame") { a in
            guard let w = self.element(for: CGWindowID(try argInt(a, 0, "wid"))) else { throw IPCServer.CommandError("no such window") }
            return self.rectDict(AX.frame(w) ?? .zero)
        }
        // tests/soak: close a test document window and quit an app the test launched, without Apple Events
        // (a LaunchAgent soak has no Automation consent for TextEdit; the app's Accessibility grant covers this)
        ipc.register("window close", help: "window close <wid> — press its close button (AX)") { a in
            guard let w = self.element(for: CGWindowID(try argInt(a, 0, "wid"))) else { throw IPCServer.CommandError("no such window") }
            var b: CFTypeRef?
            guard AXUIElementCopyAttributeValue(w, kAXCloseButtonAttribute as CFString, &b) == .success, let btn = b else {
                throw IPCServer.CommandError("window has no close button")
            }
            return AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString) == .success
        }
        ipc.register("app terminate", help: "app terminate <bundleID> — ask a running app to quit (normal quit, never force)") { a in
            let id = try arg(a, 0, "bundleID")
            return NSRunningApplication.runningApplications(withBundleIdentifier: id).map { $0.terminate() }.contains(true)
        }
        ipc.register("window set-frame", help: "window set-frame <wid> x y w h") { a in
            guard let w = self.element(for: CGWindowID(try argInt(a, 0, "wid"))) else { throw IPCServer.CommandError("no such window") }
            let r = CGRect(x: try argInt(a, 1, "x"), y: try argInt(a, 2, "y"), width: try argInt(a, 3, "w"), height: try argInt(a, 4, "h"))
            return self.rectDict(self.setFrame(w, r) ?? .zero)
        }
        ipc.register("window snap", help: "window snap <action> [wid] — \(SnapAction.allCases.map(\.rawValue).joined(separator: "|"))|repeatLast") { a in
            let name = try arg(a, 0, "action")
            let w = a.count > 1 ? self.element(for: CGWindowID(try argInt(a, 1, "wid"))) : nil
            if a.count > 1 && w == nil { throw IPCServer.CommandError("no such window") }
            if name == "repeatLast" { return w.map { _ in self.lastAction.map { self.snap($0, window: w) } ?? self.fail("nothing to repeat") } ?? self.repeatLast() }
            guard let act = SnapAction(rawValue: name) else { throw IPCServer.CommandError("unknown action") }
            return self.snap(act, window: w)
        }
        ipc.register("window display", help: "window display next|prev [wid]") { a in
            let w = a.count > 1 ? self.element(for: CGWindowID(try argInt(a, 1, "wid"))) : nil
            return self.moveToDisplay(offset: (try arg(a, 0, "dir")) == "prev" ? -1 : 1, window: w)
        }
        ipc.register("window screens", help: "visible frames (AX coords), left→right") { _ in
            Self.orderedScreens.map { ["uuid": $0.displayUUID ?? "", "visible": self.rectDict(Self.visibleFrame($0)), "frame": self.rectDict(CGGeo.toCG($0.frame))] }
        }
        ipc.register("window last", help: "last snap/display result") { _ in self.last }
        ipc.register("window conflicts", help: "running window managers that share snap shortcuts") { _ in Self.conflictingApps }
        let c = Self.conflictingApps
        if !c.isEmpty { Log.warn("snap: \(c.joined(separator: ", ")) is running and uses the same snap shortcuts — both apps will react") }
    }

    func rectDict(_ r: CGRect) -> [String: Any] { ["x": r.minX, "y": r.minY, "w": r.width, "h": r.height] }
}

extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }
