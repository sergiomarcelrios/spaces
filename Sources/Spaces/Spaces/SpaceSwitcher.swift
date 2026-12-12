import AppKit
import SpacesCore
import DockSwipe

/// Switches Spaces without SIP changes:
///  1. synthetic Dock swipe gesture (instant, no System Settings dependency),
///  2. "Switch to Desktop N" symbolic hotkeys (⌃N) — enabled on demand,
///  3. chained ⌃←/⌃→.
/// Every switch is confirmed against CGS; `auto` falls through methods and remembers the one that worked.
final class SpaceSwitcher {
    static let shared = SpaceSwitcher()

    enum Method: String, CaseIterable { case gesture, hotkey, arrows }
    private(set) var workingMethod: Method?
    private var history: [String: [String]] = [:]   // display uuid → stack of space uuids (most recent last)
    private var suppressHistory = false
    private(set) var lastSwitch: [String: Any] = [:]
    private(set) var jumpBackCount = 0
    private var confirmedAt: CFAbsoluteTime = 0          // onboarding "try it"
    var lastMethod: String { lastSwitch["method"] as? String ?? "" }
    private let historyLimit = 50

    func start() {
        SpaceManager.shared.onCurrentChange.append { [weak self] c in
            guard let self, let from = c.from, !self.suppressHistory else { return }
            var h = self.history[c.display] ?? []
            if h.last != from.uuid { h.append(from.uuid) }
            if h.count > self.historyLimit { h.removeFirst(h.count - self.historyLimit) }
            self.history[c.display] = h
        }
        StatusMenu.onSelectSpace = { [weak self] s in self?.go(to: s) }
        Shortcuts.bind(.jumpBack) { [weak self] in self?.jumpBack() }
        registerPerSpaceHotkeys()
        NotificationCenter.default.addObserver(forName: .spacesChanged, object: nil, queue: .main) { [weak self] _ in
            self?.registerPerSpaceHotkeys()
        }
        registerCommands()
    }

    // MARK: per-Space hotkeys

    private var perSpaceSignature = ""
    func registerPerSpaceHotkeys() {
        let recs = SpaceManager.shared.records.filter { ($0.hotkey ?? "").isEmpty == false }
        let sig = recs.map { "\($0.uuid)=\($0.hotkey!)" }.sorted().joined(separator: ",")
        guard sig != perSpaceSignature else { return }
        perSpaceSignature = sig
        HotkeyManager.shared.unregisterAll(prefix: "space.")
        for r in recs {
            let uuid = r.uuid
            HotkeyManager.shared.register("space.\(uuid)", Hotkey(r.hotkey!)) { [weak self] in
                guard let s = SpaceManager.shared.space(uuid: uuid) else { return }
                self?.go(to: s)
            }
        }
    }

    // MARK: history

    func previous(onDisplay d: String) -> LiveSpace? {
        let sm = SpaceManager.shared
        let cur = sm.current(onDisplay: d)?.uuid
        for u in (history[d] ?? []).reversed() where u != cur {
            if let s = sm.space(uuid: u) { return s }
        }
        return nil
    }

    /// Previous Space on the active display (falls back to most recent change on any display).
    var previousSpace: LiveSpace? {
        let sm = SpaceManager.shared
        return previous(onDisplay: sm.activeDisplayUUID)
    }

    @discardableResult
    func jumpBack() -> Bool {
        guard let p = previousSpace else { NSSound.beep(); return false }
        jumpBackCount += 1
        go(to: p)
        return true
    }

    // MARK: switching

    /// Asynchronous switch (UI paths). Completion gets elapsed ms or nil on failure.
    func go(to target: LiveSpace, completion: ((Double?) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInteractive).async {
            let r = self.switchSync(to: target)
            DispatchQueue.main.async { completion?(r) }
        }
    }

    /// Blocking switch (call off the main thread). Returns elapsed ms when CGS confirms, nil on failure.
    /// While the user (or we) hold a window with the mouse button down, the Dock swipe is ignored by macOS; the
    /// keyboard switches carry the held window along. Doesn't change the remembered working method.
    func switchWhileHolding(to target: LiveSpace) -> Double? {
        switchSync(to: target, methods: [.hotkey, .arrows], remember: false)
    }

    func switchSync(to target: LiveSpace, method forced: Method? = nil, methods: [Method]? = nil, remember: Bool = true) -> Double? {
        let t0 = CFAbsoluteTimeGetCurrent()
        let sm = SpaceManager.shared
        let (cur, ok) = IPCServer.main { () -> (LiveSpace?, Bool) in
            sm.refresh()
            return (sm.current(onDisplay: target.displayUUID), sm.space(uuid: target.uuid) != nil)
        }
        guard ok else { return nil }
        if cur?.uuid == target.uuid {
            IPCServer.main { focusDisplay(target.displayUUID) }
            return 0
        }
        let configured = Method(rawValue: Settings.current.switchMethod)
        var order: [Method] = methods ?? forced.map { [$0] } ?? (configured.map { [$0] } ?? [])
        if order.isEmpty {
            order = Method.allCases
            if let w = workingMethod { order.removeAll { $0 == w }; order.insert(w, at: 0) }
        }
        for m in order {
            let posted = IPCServer.main { perform(m, to: target, from: cur) }
            guard posted else { continue }
            if waitForCurrent(target, timeout: m == .arrows ? 2.5 : 0.8) {
                let ms = (confirmedAt - t0) * 1000
                if remember && forced == nil && methods == nil { workingMethod = m }
                lastSwitch = ["method": m.rawValue, "ms": ms, "target": target.uuid]
                Log.info("switch: → \(target.globalIndex) via \(m.rawValue) in \(Int(ms)) ms")
                return ms
            }
            Log.warn("switch: \(m.rawValue) did not reach \(target.globalIndex)")
        }
        lastSwitch = ["method": "none", "ms": -1, "target": target.uuid]
        return nil
    }

    private func waitForCurrent(_ target: LiveSpace, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if currentSpaceID(display: target.displayUUID) == target.id {
                confirmedAt = CFAbsoluteTimeGetCurrent()          // the switch is done here; the refresh below is bookkeeping
                IPCServer.main { SpaceManager.shared.refresh() }
                return true
            }
            usleep(4_000)
        }
        return false
    }

    /// Direct CGS read (no full refresh) for fast polling.
    private func currentSpaceID(display: String) -> Int {
        if let f = PrivateAPI.displayCurrentSpace {
            return Int(f(PrivateAPI.connection, display as CFString))
        }
        let raw = PrivateAPI.managedDisplaySpaces()
        let d = raw.first { ($0["Display Identifier"] as? String) == display }
        return ((d?["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.intValue ?? -1
    }

    private func perform(_ m: Method, to target: LiveSpace, from cur: LiveSpace?) -> Bool {
        let sm = SpaceManager.shared
        guard let d = sm.displays.first(where: { $0.uuid == target.displayUUID }),
              let ti = d.spaces.firstIndex(where: { $0.uuid == target.uuid }) else { return false }
        let ci = d.spaces.firstIndex { $0.id == d.currentSpaceID } ?? 0
        let delta = ti - ci
        focusDisplay(target.displayUUID)
        switch m {
        case .gesture:
            guard delta != 0 else { return false }
            for _ in 0..<abs(delta) { DockSwipe.post(right: delta > 0) }
            return true
        case .hotkey:
            guard !target.isFullscreen, let n = symbolicDesktopNumber(target), n <= 16 else { return false }
            return SymbolicHotkeys.post(id: 117 + n)
        case .arrows:
            guard delta != 0 else { return false }
            for i in 0..<abs(delta) {
                if !SymbolicHotkeys.post(id: delta > 0 ? 81 : 79) { return false }
                if i < abs(delta) - 1 { usleep(250_000) }
            }
            return true
        }
    }

    /// "Switch to Desktop N" numbering is global over regular desktops in raw CGS display order (verified on macOS 27).
    private func symbolicDesktopNumber(_ s: LiveSpace) -> Int? { s.cgsDesktopNumber > 0 ? s.cgsDesktopNumber : nil }

    /// Ensure the target display is the one the swipe / hotkey acts on: move the cursor there if it isn't.
    func focusDisplay(_ uuid: String) {
        guard let screen = SpaceManager.shared.screen(forDisplay: uuid) else { return }
        if NSScreen.underMouse == screen { return }
        let primaryH = NSScreen.primary?.frame.height ?? screen.frame.maxY
        let p = CGPoint(x: screen.frame.midX, y: primaryH - screen.frame.midY)
        CGWarpMouseCursorPosition(p)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    // MARK: CLI

    private func registerCommands() {
        let ipc = IPCServer.shared
        let sm = SpaceManager.shared
        ipc.register("space goto", help: "space goto <N|uuid|name> [gesture|hotkey|arrows] — blocking, returns ms", onMain: false) { a in
            guard let s = IPCServer.main({ sm.resolve((try? arg(a, 0, "space")) ?? "") }) else { throw IPCServer.CommandError("no such space") }
            let m = a.count > 1 ? Method(rawValue: a[1]) : nil
            guard let ms = self.switchSync(to: s, method: m) else { throw IPCServer.CommandError("switch failed") }
            return ["ms": ms, "method": self.lastSwitch["method"] ?? "", "space": IPCServer.main { sm.json(s) }] as [String: Any]
        }
        ipc.register("space back", help: "jump back on active display", onMain: false) { _ in
            guard let p = IPCServer.main({ self.previousSpace }) else { throw IPCServer.CommandError("no history") }
            guard let ms = self.switchSync(to: p) else { throw IPCServer.CommandError("switch failed") }
            return ["ms": ms, "space": IPCServer.main { sm.json(p) }] as [String: Any]
        }
        ipc.register("space history", help: "per-display history stacks") { _ in self.history }
        ipc.register("space hotkey", help: "space hotkey <N> <combo|none>") { a in
            guard let s = sm.resolve(try arg(a, 0, "space")) else { throw IPCServer.CommandError("no such space") }
            let c = try arg(a, 1, "combo")
            if c != "none" && Hotkey(c) == nil { throw IPCServer.CommandError("bad combo") }
            sm.update(s.uuid) { $0.hotkey = c == "none" ? nil : Hotkey(c)!.serialized }
            self.registerPerSpaceHotkeys()
            return sm.json(s)
        }
        ipc.register("switch info", help: "switch methods status") { _ in
            [
                "workingMethod": self.workingMethod?.rawValue ?? "", "configured": Settings.current.switchMethod,
                "last": self.lastSwitch, "symbolic": SymbolicHotkeys.status(),
            ] as [String: Any]
        }
        ipc.register("switch desktop-shortcuts", help: "switch desktop-shortcuts [on|off] — ⌃N Switch to Desktop N", onMain: false) { a in
            if let v = a.first { SymbolicHotkeys.setDesktopShortcutsPersistent(v == "on") }
            return SymbolicHotkeys.desktopShortcutsEnabled
        }
        ipc.register("spike swipe", help: "spike swipe <left|right> — post one Dock swipe") { a in
            DockSwipe.post(right: (a.first ?? "right") == "right"); return true
        }
    }
}

/// Synthetic Dock-swipe gesture — vendored C from jurplel/InstantSpaceSwitcher (MIT), macOS 27 IOHID-augmented path.
enum DockSwipe {
    static func post(right: Bool) { _ = dockswipe_switch(right, 9999) }
}

/// com.apple.symbolichotkeys: 79/81 = Move left/right a space, 118…133 = Switch to Desktop 1…16.
enum SymbolicHotkeys {
    static func value(_ id: Int) -> (key: UInt16, mods: UInt32)? {
        guard let f = PrivateAPI.getSymbolicHotKeyValue else { return nil }
        var ch: UInt16 = 0, key: UInt16 = 0, mods: UInt32 = 0
        guard f(Int32(id), &ch, &key, &mods) == .success, key != 0xFFFF else { return nil }
        return (key, mods)
    }

    static func enabled(_ id: Int) -> Bool { PrivateAPI.isSymbolicHotKeyEnabled?(Int32(id)) ?? false }

    /// Post the key combo bound to a symbolic hotkey, enabling it for this session if needed.
    static func post(id: Int) -> Bool {
        guard let v = value(id) else { Log.warn("symbolic hotkey \(id) has no binding"); return false }
        if !enabled(id) { _ = PrivateAPI.setSymbolicHotKeyEnabled?(Int32(id), true) }
        let src = CGEventSource(stateID: .hidSystemState)
        let flags = CGEventFlags(rawValue: UInt64(v.mods))
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: v.key, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: v.key, keyDown: false) else { return false }
        down.flags = flags; up.flags = flags
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }

    /// Persistently enable/disable "Switch to Desktop N" (118…126) in com.apple.symbolichotkeys and apply
    /// (activateSettings -u). Settings → Advanced exposes this as a one-click toggle.
    static func setDesktopShortcutsPersistent(_ on: Bool) {
        var cmds: [String] = []
        for n in 1...9 {
            let id = 117 + n
            let key = [18, 19, 20, 21, 23, 22, 26, 28, 25][n - 1]
            let ch = 48 + n
            cmds.append("defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add \(id) " +
                        "'<dict><key>enabled</key><\(on ? "true" : "false")/><key>value</key><dict><key>parameters</key>" +
                        "<array><integer>\(ch)</integer><integer>\(key)</integer><integer>262144</integer></array>" +
                        "<key>type</key><string>standard</string></dict></dict>'")
        }
        cmds.append("/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u")
        shell(cmds.joined(separator: " && "), timeout: 15)
        for n in 1...9 { _ = PrivateAPI.setSymbolicHotKeyEnabled?(Int32(117 + n), on) }
        Log.info("symbolic desktop shortcuts ⌃1…⌃9 \(on ? "enabled" : "disabled")")
    }

    static var desktopShortcutsEnabled: Bool { enabled(118) }

    static func status() -> [String: Any] {
        var r: [String: Any] = [:]
        for id in [79, 81] + Array(118...127) {
            let v = value(id)
            r["\(id)"] = ["enabled": enabled(id), "key": v.map { Int($0.key) } ?? -1, "mods": v.map { Int($0.mods) } ?? -1]
        }
        return r
    }
}
