import AppKit
import ApplicationServices
import SpacesCore

/// Move window to another Space by dragging.
/// While dragging a window by its title bar, press the modifier (default Shift) → a bar of all Spaces appears at the top
/// of the screen. Hover a chip, release the modifier → switch to that Space and the held window comes along.
/// Click-to-pin mode: a quick tap keeps the bar open; tap again (or drop on a chip) to confirm. Esc cancels.
final class MoveToSpaceBar {
    static let shared = MoveToSpaceBar()
    let bar = SpaceChipBar(name: "Move to Space")

    private var buttonDown = false
    private var downAt: CGPoint = .zero
    private var dragging = false
    private var modDown = false
    private var modDownTime = Date.distantPast
    private var pinned = false
    private var wid: CGWindowID = 0
    private(set) var isActive = false
    private(set) var last: [String: Any] = [:]
    private var hitDebug = ""
    static let tapMax: TimeInterval = 0.35

    func start() {
        EventTap.shared.add("move-to-space") { [weak self] type, e in self?.handle(type, e) ?? false }
        IPCServer.shared.register("movebar state") { _ in self.state() }
        IPCServer.shared.register("movebar hit", help: "movebar hit <x> <y> — dragged-window hit test (CG coords)") { a in
            let p = CGPoint(x: Double(try argInt(a, 0, "x")), y: Double(try argInt(a, 1, "y")))
            return ["wid": self.draggedWindow(at: p).map { Int($0) } ?? 0, "debug": self.hitDebug]
        }
    }

    private var modifierFlag: CGEventFlags {
        switch Settings.current.moveToSpaceModifier {
        case "ctrl", "control": return .maskControl
        case "alt", "option": return .maskAlternate
        case "cmd", "command": return .maskCommand
        default: return .maskShift
        }
    }

    private var trace: [String] = []
    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        let p = e.location
        if type != .mouseMoved && type != .leftMouseDragged || isActive {
            trace.append("\(type.rawValue)@\(Int(p.x)),\(Int(p.y)) f=\(e.flags.rawValue & 0xff0000) bd=\(buttonDown) dr=\(dragging) act=\(isActive)")
            if trace.count > 20 { trace.removeFirst() }
        }
        switch type {
        case .leftMouseDown:
            buttonDown = true; downAt = p; dragging = false
        case .leftMouseDragged:
            if !dragging && hypot(p.x - downAt.x, p.y - downAt.y) > 4 { dragging = true }
            if isActive { bar.hovered = bar.chip(atCG: p)?.uuid }
        case .mouseMoved:
            if isActive { bar.hovered = bar.chip(atCG: p)?.uuid }
        case .leftMouseUp:
            buttonDown = false; dragging = false
            if isActive {
                if let u = bar.chip(atCG: p)?.uuid { confirm(u, held: false, via: "drop") } else { cancel("drop-outside") }
            }
        case .flagsChanged:
            let now = e.flags.contains(modifierFlag)
            if now && !modDown { modDown = true; modDownTime = Date(); modPressed(p) }
            else if !now && modDown { modDown = false; modReleased(p) }
        case .keyDown:
            if isActive && e.getIntegerValueField(.keyboardEventKeycode) == 53 { cancel("esc"); return true }
        default: break
        }
        return false
    }

    private func modPressed(_ p: CGPoint) {
        if isActive { return }   // second tap in pin mode confirms on release
        guard !GridController.shared.isOpen else { return }   // grid: ⇧ on drop = swap
        guard buttonDown, dragging, let w = draggedWindow(at: p) ?? draggedWindow(at: downAt) else { return }
        wid = w
        pinned = false
        isActive = true
        HoverStrip.shared.hide()
        SpaceManager.shared.refresh()
        bar.title = "Move window to…  (release \(modName) to go · Esc cancels)"
        bar.show(on: CGGeo.screen(at: p) ?? NSScreen.main!)
        bar.setClickable(false)
        bar.hovered = bar.chip(atCG: p)?.uuid
        last = ["action": "shown", "wid": wid]
    }

    private func modReleased(_ p: CGPoint) {
        guard isActive else { return }
        let quick = Date().timeIntervalSince(modDownTime) < Self.tapMax
        if Settings.current.moveToSpaceClickToPin && quick && !pinned {
            pinned = true
            bar.title = "Move window to…  (tap \(modName) or drop on a Space · Esc cancels)"
            last = ["action": "pinned", "wid": wid]
            return
        }
        if let u = bar.chip(atCG: p)?.uuid ?? bar.hovered { confirm(u, held: buttonDown, via: pinned ? "tap" : "release") }
        else { cancel("no-target") }
    }

    private var modName: String {
        ["ctrl": "⌃", "control": "⌃", "alt": "⌥", "option": "⌥", "cmd": "⌘", "command": "⌘"][Settings.current.moveToSpaceModifier] ?? "⇧"
    }

    private func cancel(_ why: String) {
        isActive = false; pinned = false
        bar.hide()
        last = ["action": "cancel", "reason": why, "wid": wid]
    }

    /// `held`: the user is still holding the window → switching carries it (moving across displays first if needed).
    /// Otherwise (dropped) the window is moved with SpaceMover.
    private func confirm(_ uuid: String, held: Bool, via: String) {
        isActive = false; pinned = false
        bar.hide()
        guard let target = SpaceManager.shared.space(uuid: uuid) else { return }
        let w = wid
        last = ["action": "confirm", "via": via, "wid": w, "target": target.id, "held": held, "result": "pending"]
        if target.isCurrent && SpaceManager.shared.displayUUID(ofWindow: w) == target.displayUUID {
            last["result"] = "already-there"; return
        }
        DispatchQueue.global(qos: .userInteractive).async {
            var ok = false, method = ""
            if held {
                let srcDisp = IPCServer.main { SpaceManager.shared.displayUUID(ofWindow: w) }
                if srcDisp != target.displayUUID { Self.dragCursor(toDisplay: target.displayUUID) }
                method = "carry"
                if target.isCurrent || SpaceSwitcher.shared.switchWhileHolding(to: target) != nil {
                    // the held window joins the new Space; confirm with CGS
                    let end = Date().addingTimeInterval(1.0)
                    while Date() < end && !ok { ok = SpaceMover.windowSpaces(w) == [target.id]; if !ok { usleep(20_000) } }
                }
            } else {
                let r = SpaceMover.move(w, to: target)
                ok = r.ok; method = r.method
            }
            DispatchQueue.main.async {
                self.last["result"] = ok ? "ok" : "failed"; self.last["method"] = method
                Log.info("movebar: window \(w) → space \(target.id) via \(via)/\(method): \(ok)")
            }
        }
    }

    /// While the button is held, move the pointer (and the dragged window) to the target display's upper middle.
    static func dragCursor(toDisplay uuid: String) {
        guard let scr = IPCServer.main({ SpaceManager.shared.screen(forDisplay: uuid) }) else { return }
        let f = CGGeo.toCG(scr.frame)
        let to = CGPoint(x: f.midX, y: f.minY + min(220, f.height / 4))
        let from = CGEvent(source: nil)?.location ?? to
        let src = CGEventSource(stateID: .hidSystemState)
        var prev = from
        for i in 1...16 {
            let t = CGFloat(i) / 16
            let pt = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            if let ev = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
                ev.setIntegerValueField(.mouseEventDeltaX, value: Int64((pt.x - prev.x).rounded()))
                ev.setIntegerValueField(.mouseEventDeltaY, value: Int64((pt.y - prev.y).rounded()))
                ev.post(tap: .cghidEventTap)
            }
            prev = pt
            usleep(16_000)
        }
        usleep(150_000)
    }

    /// The window whose title bar is under `p` (top 40 px of the window frame), excluding our own windows.
    func draggedWindow(at p: CGPoint) -> CGWindowID? {
        let sys = AXUIElementCreateSystemWide()
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el) == .success, var e = el else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        if pid == getpid() { return nil }
        for _ in 0..<12 {
            if AX.role(e) == kAXWindowRole as String { break }
            if let w: AXUIElement = AX.attr(e, kAXWindowAttribute) { e = w; break }
            guard let parent: AXUIElement = AX.attr(e, kAXParentAttribute) else { return nil }
            e = parent
        }
        hitDebug = "role=\(AX.role(e)) frame=\(String(describing: AX.frame(e))) p=\(p)"
        guard AX.role(e) == kAXWindowRole as String, let f = AX.frame(e) else { return nil }
        guard p.y >= f.minY - 2, p.y <= f.minY + 40, p.x >= f.minX, p.x <= f.maxX else { return nil }
        return PrivateAPI.windowID(of: e)
    }

    func state() -> [String: Any] {
        ["active": isActive, "pinned": pinned, "buttonDown": buttonDown, "dragging": dragging, "modifier": Settings.current.moveToSpaceModifier,
         "clickToPin": Settings.current.moveToSpaceClickToPin, "last": last, "screen": bar.screenUUID ?? "",
         "chips": isActive ? bar.globalChips() : [], "hovered": bar.hovered ?? "", "trace": trace,
         "frame": ["x": bar.frame.minX, "y": bar.frame.minY, "w": bar.frame.width, "h": bar.frame.height]]
    }
}

extension SpaceManager {
    /// Display a window currently lives on (via its Space ids).
    func displayUUID(ofWindow wid: CGWindowID) -> String? {
        let ids = Set(PrivateAPI.spaces(forWindow: wid))
        return displays.first { d in d.spaces.contains { ids.contains($0.id) } }?.uuid
    }
}
