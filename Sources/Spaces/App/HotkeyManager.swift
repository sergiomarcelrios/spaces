import AppKit
import Carbon.HIToolbox
import SwiftUI
import SpacesCore

/// Global hotkeys via Carbon RegisterEventHotKey (replaces KeyboardShortcuts — see STATUS phase 0).
final class HotkeyManager {
    static let shared = HotkeyManager()

    private struct Reg { let ref: EventHotKeyRef; let hotkey: Hotkey; let down: () -> Void; let up: (() -> Void)? }
    private var regs: [UInt32: Reg] = [:]
    private var idsByName: [String: UInt32] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false
    private(set) var lastFired: [String: Date] = [:]
    private(set) var failures: [String: OSStatus] = [:]

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let kind = GetEventKind(event)
            HotkeyManager.shared.fire(id: hk.id, pressed: kind == UInt32(kEventHotKeyPressed))
            return noErr
        }, specs.count, &specs, nil, nil)
    }

    private func fire(id: UInt32, pressed: Bool) {
        guard let r = regs[id] else { return }
        if let name = idsByName.first(where: { $0.value == id })?.key, pressed { lastFired[name] = Date() }
        if pressed { r.down() } else { r.up?() }
    }

    static func carbonMods(_ m: Hotkey.Mods) -> UInt32 {
        var c: UInt32 = 0
        if m.contains(.command) { c |= UInt32(cmdKey) }
        if m.contains(.option) { c |= UInt32(optionKey) }
        if m.contains(.control) { c |= UInt32(controlKey) }
        if m.contains(.shift) { c |= UInt32(shiftKey) }
        return c
    }

    /// Registers (or replaces) a named hotkey. Returns false if the OS refused it.
    @discardableResult
    func register(_ name: String, _ hotkey: Hotkey?, down: @escaping () -> Void, up: (() -> Void)? = nil) -> Bool {
        installHandler()
        unregister(name)
        guard let hotkey else { return true }
        let id = nextID; nextID += 1
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(UInt32(hotkey.keyCode), Self.carbonMods(hotkey.mods),
                                     EventHotKeyID(signature: OSType(0x5350_4345), id: id), GetApplicationEventTarget(), 0, &ref)
        guard st == noErr, let ref else {
            failures[name] = st
            Log.warn("hotkey: \(name) \(hotkey.display) failed (\(st)) — taken by another app?")
            return false
        }
        failures.removeValue(forKey: name)
        regs[id] = Reg(ref: ref, hotkey: hotkey, down: down, up: up)
        idsByName[name] = id
        return true
    }

    func unregister(_ name: String) {
        guard let id = idsByName.removeValue(forKey: name), let r = regs.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(r.ref)
    }

    func unregisterAll(prefix: String) {
        for n in idsByName.keys where n.hasPrefix(prefix) { unregister(n) }
    }

    func hotkey(_ name: String) -> Hotkey? { idsByName[name].flatMap { regs[$0]?.hotkey } }
    var registered: [String: String] { idsByName.compactMapValues { regs[$0]?.hotkey.display } }

    /// Temporarily disable all (while recording a new shortcut).
    func suspend(_ on: Bool) {
        for (id, r) in regs {
            if on { UnregisterEventHotKey(r.ref) } else {
                var ref: EventHotKeyRef?
                RegisterEventHotKey(UInt32(r.hotkey.keyCode), Self.carbonMods(r.hotkey.mods),
                                    EventHotKeyID(signature: OSType(0x5350_4345), id: id), GetApplicationEventTarget(), 0, &ref)
                if let ref { regs[id] = Reg(ref: ref, hotkey: r.hotkey, down: r.down, up: r.up) }
            }
        }
    }

    /// Simulate a press (CLI testing of the action path without a key event).
    func trigger(_ name: String) -> Bool {
        guard let id = idsByName[name] else { return false }
        fire(id: id, pressed: true); fire(id: id, pressed: false); return true
    }
}

/// Named app shortcuts backed by Settings.shortcuts (falls back to ShortcutName.defaultHotkey; "" = disabled).
enum Shortcuts {
    private static var actions: [ShortcutName: (down: () -> Void, up: (() -> Void)?)] = [:]

    static func hotkey(_ n: ShortcutName) -> Hotkey? {
        let s = Settings.current.shortcuts[n.rawValue] ?? n.defaultHotkey
        return s.isEmpty ? nil : Hotkey(s)
    }

    static func set(_ n: ShortcutName, _ h: Hotkey?) {
        var st = Settings.current
        st.shortcuts[n.rawValue] = h?.serialized ?? ""
        Settings.current = st
        apply(n)
    }

    static func bind(_ n: ShortcutName, down: @escaping () -> Void, up: (() -> Void)? = nil) {
        actions[n] = (down, up)
        apply(n)
    }

    static func apply(_ n: ShortcutName) {
        guard let a = actions[n] else { return }
        HotkeyManager.shared.register("app." + n.rawValue, hotkey(n), down: a.down, up: a.up)
    }

    static var bound: [ShortcutName] { Array(actions.keys) }

    static func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("hotkey list", help: "registered global hotkeys") { _ in
            [
                "registered": HotkeyManager.shared.registered,
                "failures": HotkeyManager.shared.failures.mapValues { Int($0) },
                "named": Dictionary(uniqueKeysWithValues: ShortcutName.allCases.map { ($0.rawValue, hotkey($0)?.display ?? "") }),
            ] as [String: Any]
        }
        ipc.register("hotkey set", help: "hotkey set <name> <combo|none>") { a in
            guard let n = ShortcutName(rawValue: try arg(a, 0, "name")) else { throw IPCServer.CommandError("unknown shortcut") }
            let c = try arg(a, 1, "combo")
            set(n, c == "none" ? nil : Hotkey(c))
            return hotkey(n)?.display ?? ""
        }
        ipc.register("hotkey trigger", help: "hotkey trigger <registered-name> — simulate press") { a in
            HotkeyManager.shared.trigger(try arg(a, 0, "name"))
        }
        ipc.register("hotkey last-fired", help: "timestamps of last real presses") { _ in
            HotkeyManager.shared.lastFired.mapValues { $0.timeIntervalSince1970 }
        }
    }
}

// MARK: - Recorder UI

/// Click → "Type shortcut…" → next key combo with ≥1 modifier (or F-key) is captured. Esc cancels, ⌫ clears.
final class HotkeyRecorderView: NSButton {
    var hotkey: Hotkey? { didSet { updateTitle() } }
    var onChange: ((Hotkey?) -> Void)?
    private var monitor: Any?
    private var recording = false { didSet { updateTitle() } }

    init(hotkey: Hotkey?) {
        self.hotkey = hotkey
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self; action = #selector(toggle)
        updateTitle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() {
        title = recording ? "Type shortcut…" : (hotkey?.display ?? "Record Shortcut")
    }

    @objc private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        HotkeyManager.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let self else { return e }
            let code = e.keyCode
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if code == 53 { self.stop(); return nil }                         // Esc
            if code == 51 && f.isDisjoint(with: [.command, .control, .option]) { // ⌫ clears
                self.hotkey = nil; self.onChange?(nil); self.stop(); return nil
            }
            var m: Hotkey.Mods = []
            if f.contains(.command) { m.insert(.command) }; if f.contains(.option) { m.insert(.option) }
            if f.contains(.control) { m.insert(.control) }; if f.contains(.shift) { m.insert(.shift) }
            let isFKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].contains(Int(code))
            guard !m.subtracting(.shift).isEmpty || isFKey else { NSSound.beep(); return nil }
            let h = Hotkey(keyCode: code, mods: m)
            self.hotkey = h; self.onChange?(h); self.stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotkeyManager.shared.suspend(false)
    }
}

struct HotkeyRecorder: NSViewRepresentable {
    var hotkey: Hotkey?
    var onChange: (Hotkey?) -> Void
    func makeNSView(context: Context) -> HotkeyRecorderView {
        let v = HotkeyRecorderView(hotkey: hotkey); v.onChange = onChange; return v
    }
    func updateNSView(_ v: HotkeyRecorderView, context: Context) {
        if v.hotkey != hotkey { v.hotkey = hotkey }
        v.onChange = onChange
    }
}
