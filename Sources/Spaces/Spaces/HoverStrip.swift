import AppKit
import SpacesCore

/// Hover strip: pointer resting on the very top edge of a display (notch area on a MacBook) for >150 ms
/// reveals a bar of all Spaces just under the menu bar; click a chip to switch. Leaves when the pointer moves away.
final class HoverStrip {
    static let shared = HoverStrip()
    let bar = SpaceChipBar(name: "Hover Strip")
    static let dwell: TimeInterval = 0.15
    private var dwellTimer: Timer?
    private(set) var lastAction = ""
    private(set) var shownAt: Date?
    private var pressed: String?

    func start() {
        EventTap.shared.add("hover-strip") { [weak self] type, e in
            guard let self else { return false }
            // clicks on a chip are taken here (the panel never activates, so SwiftUI may not get the first click)
            // fire on mouse-up: the Dock swipe is ignored while a button is held
            if type == .leftMouseDown, self.bar.isVisible, !MoveToSpaceBar.shared.isActive, let c = self.bar.chip(atCG: e.location) {
                self.pressed = c.uuid; return true
            }
            if type == .leftMouseUp, let u = self.pressed {
                self.pressed = nil
                if self.bar.chip(atCG: e.location)?.uuid == u { self.clicked(u) }
                return true
            }
            guard type == .mouseMoved || type == .leftMouseDragged else { return false }
            self.moved(e.location, dragging: type == .leftMouseDragged)
            return false
        }
        IPCServer.shared.register("strip state") { _ in self.state() }
        IPCServer.shared.register("strip show") { _ in
            if let s = NSScreen.underMouse { self.show(on: s) }; return self.state()
        }
        IPCServer.shared.register("strip hide") { _ in self.hide(); return self.state() }
    }

    private func moved(_ p: CGPoint, dragging: Bool) {
        if bar.isVisible {
            if !bar.roamRect().contains(p) && !atTopEdge(p) { hide(); lastAction = "left"; Log.info("strip: left at \(p) roam=\(bar.roamRect())") }
            else { bar.hovered = bar.chip(atCG: p)?.uuid }
            return
        }
        guard Settings.current.hoverStripEnabled, !dragging, !MoveToSpaceBar.shared.isActive, !GridController.shared.isOpen else { cancelDwell(); return }
        if atTopEdge(p) {
            if dwellTimer == nil {
                dwellTimer = Timer.scheduledTimer(withTimeInterval: Self.dwell, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    self.dwellTimer = nil
                    let now = CGEvent(source: nil)?.location ?? p
                    if self.atTopEdge(now), let s = CGGeo.screen(at: now) { self.show(on: s); self.lastAction = "dwell" }
                }
            }
        } else { cancelDwell() }
    }

    private func cancelDwell() { dwellTimer?.invalidate(); dwellTimer = nil }

    /// Top pixel row of the display under the pointer.
    func atTopEdge(_ p: CGPoint) -> Bool {
        guard let s = CGGeo.screen(at: p) else { return false }
        let top = CGGeo.primaryHeight - s.frame.maxY
        return p.y <= top + 1
    }

    func show(on screen: NSScreen) {
        guard !MoveToSpaceBar.shared.isActive else { return }
        SpaceManager.shared.refresh()
        bar.title = ""
        bar.show(on: screen)
        bar.setClickable(true)
        shownAt = Date()
    }

    func hide() { bar.hide(); cancelDwell() }

    func clicked(_ uuid: String) {
        if MoveToSpaceBar.shared.isActive { return }
        lastAction = "click"
        hide()
        if let s = SpaceManager.shared.space(uuid: uuid) { SpaceSwitcher.shared.go(to: s) }
    }

    func state() -> [String: Any] {
        ["visible": bar.isVisible, "enabled": Settings.current.hoverStripEnabled, "lastAction": lastAction,
         "screen": bar.screenUUID ?? "", "chips": bar.isVisible ? bar.globalChips() : [],
         "frame": ["x": bar.frame.minX, "y": bar.frame.minY, "w": bar.frame.width, "h": bar.frame.height]]
    }
}
