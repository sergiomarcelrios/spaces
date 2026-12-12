import AppKit
import ApplicationServices
import SwiftUI
import SpacesCore

/// Mission Control labels.
///
/// macOS 27: Mission Control UI lives in the **WindowManager** process (Dock on older systems). While MC is open it
/// exposes, per display, `AXGroup id=mc.display` → `AXGroup "Spaces Bar" id=mc.spaces` → `AXList id=mc.spaces.list`
/// → one `AXButton` per Space (CGS order, fullscreen spaces included). A button's AX position is the **center** of its
/// thumbnail; its native title text sits at center.y + 53 in both the collapsed (text pills) and the hover-expanded
/// (thumbnails) bar. We cover that title with our own pill: icon + name, Space color, current marker.
/// Proof: `Spikes/MCLabels/prove.sh`.
final class MCLabels {
    static let shared = MCLabels()

    struct Slot: Equatable {
        var displayUUID: String
        var index: Int          // position in the Spaces bar
        var center: CGPoint     // AX (top-left global) thumbnail center
        var size: CGSize
        var title: String
    }

    private(set) var isOpen = false
    private(set) var slots: [Slot] = []
    private(set) var openedAt: Date?
    private(set) var detectMs: Int = -1
    private var panels: [NSPanel] = []
    private var hosts: [NSHostingView<MCLabelView>] = []
    private var idleTimer: Timer?
    private var fastTimer: Timer?
    private var hostApps: [AXUIElement] = []
    private var lastHostScan = Date.distantPast
    private var openSince = Date.distantPast
    static let titleOffset: CGFloat = 53

    func start() {
        // Idle detection at 5 Hz (one AX children read); 30 Hz frame tracking while MC is open.
        idleTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.idleTick() }
        idleTimer?.tolerance = 0.05
        registerCommands()
    }

    // MARK: detection

    private func hostElements() -> [AXUIElement] {
        if hostApps.isEmpty || Date().timeIntervalSince(lastHostScan) > 10 {
            lastHostScan = Date()
            let ids = ["com.apple.WindowManager", "com.apple.dock"]
            hostApps = ids.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
                .map { AXUIElementCreateApplication($0.processIdentifier) }
        }
        return hostApps
    }

    /// The `mc.display` groups of whichever host process currently shows Mission Control.
    private func displayGroups() -> [AXUIElement] {
        for app in hostElements() {
            let groups = AX.children(app).filter { AX.identifier($0) == "mc.display" }
            if !groups.isEmpty { return groups }
            // older layout: app → "Mission Control" group → display groups
            if let mc = AX.children(app).first(where: { AX.identifier($0) == "mc" }) {
                let g = AX.children(mc).filter { AX.identifier($0) == "mc.display" }
                if !g.isEmpty { return g }
            }
        }
        return []
    }

    private func idleTick() {
        guard Settings.current.missionControlLabels, AXIsProcessTrusted() else { if isOpen { close() }; return }
        if isOpen { return }
        let groups = displayGroups()
        if !groups.isEmpty { open(groups) }
    }

    private func open(_ groups: [AXUIElement]) {
        isOpen = true
        openedAt = Date()
        openSince = Date()
        SpaceManager.shared.refresh()
        update(groups)
        fastTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.fastTick() }
        RunLoop.main.add(fastTimer!, forMode: .common)
        Log.info("mc: open, \(slots.count) slots")
    }

    private func fastTick() {
        let groups = displayGroups()
        if groups.isEmpty { close(); return }
        update(groups)
    }

    func close() {
        fastTimer?.invalidate(); fastTimer = nil
        isOpen = false
        slots = []
        for p in panels { p.orderOut(nil) }
        Log.info("mc: closed")
    }

    // MARK: reading the Spaces bar

    static func readSlots(_ groups: [AXUIElement]) -> [Slot] {
        var out: [Slot] = []
        for g in groups {
            guard let gf = AX.frame(g), let disp = displayUUID(forAXFrame: gf) else { continue }
            guard let bar = AX.children(g).first(where: { AX.identifier($0) == "mc.spaces" }),
                  let list = AX.children(bar).first(where: { AX.identifier($0) == "mc.spaces.list" }) else { continue }
            for (i, b) in AX.children(list).enumerated() where AX.role(b) == kAXButtonRole as String {
                guard let p = AX.position(b), let s = AX.size(b) else { continue }
                out.append(Slot(displayUUID: disp, index: i, center: p, size: s, title: AX.title(b)))
            }
        }
        return out
    }

    /// AX frames are top-left global; match against NSScreen frames converted the same way.
    static func displayUUID(forAXFrame f: CGRect) -> String? {
        let ph = NSScreen.primary?.frame.height ?? 0
        let best = NSScreen.screens.min { a, b in dist(a, f, ph) < dist(b, f, ph) }
        return best?.displayUUID
    }

    private static func dist(_ s: NSScreen, _ f: CGRect, _ ph: CGFloat) -> CGFloat {
        let tl = CGPoint(x: s.frame.minX, y: ph - s.frame.maxY)
        return abs(tl.x - f.minX) + abs(tl.y - f.minY) + abs(s.frame.width - f.width)
    }

    private func update(_ groups: [AXUIElement]) {
        let new = Self.readSlots(groups)
        if new == slots && panels.prefix(new.count).allSatisfy(\.isVisible) { return }
        slots = new
        if detectMs < 0, let o = openedAt { detectMs = Int(Date().timeIntervalSince(o) * 1000) }
        layout()
    }

    // MARK: drawing

    struct Label: Equatable { var name: String; var colorHex: String; var icon: SpaceIcon; var number: Int; var current: Bool; var fullscreen: Bool }

    func label(for slot: Slot) -> Label? {
        let sm = SpaceManager.shared
        guard let d = sm.displays.first(where: { $0.uuid == slot.displayUUID }), let s = d.spaces[safe: slot.index] else { return nil }
        let rec = sm.record(s.uuid)
        return Label(name: sm.name(for: s), colorHex: rec?.colorHex ?? "#888888", icon: rec?.icon ?? .none,
                     number: s.globalIndex, current: s.isCurrent, fullscreen: s.isFullscreen)
    }

    /// Cocoa frame for a slot's label pill. Width limited so neighbouring pills never overlap.
    func pillFrame(_ slot: Slot, width want: CGFloat) -> NSRect {
        let ph = NSScreen.primary?.frame.height ?? 0
        let neighbours = slots.filter { $0.displayUUID == slot.displayUUID && $0.index != slot.index }
        let gap = neighbours.map { abs($0.center.x - slot.center.x) }.min() ?? 10_000
        let w = min(want, max(gap - 6, 40), 240)
        let h: CGFloat = 24
        let cy = slot.center.y + Self.titleOffset
        return NSRect(x: (slot.center.x - w / 2).rounded(), y: (ph - cy - h / 2).rounded(), width: w.rounded(), height: h)
    }

    private func layout() {
        while panels.count < slots.count { makePanel() }
        for (i, slot) in slots.enumerated() {
            let p = panels[i], host = hosts[i]
            guard let l = label(for: slot) else { p.orderOut(nil); continue }
            host.rootView = MCLabelView(label: l)
            let want = host.fittingSize.width
            p.setFrame(pillFrame(slot, width: want), display: true)
            if !p.isVisible { p.orderFrontRegardless() }
        }
        for p in panels.dropFirst(slots.count) where p.isVisible { p.orderOut(nil) }
    }

    private func makePanel() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 24),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.title = "Spaces MC Label"
        let h = NSHostingView(rootView: MCLabelView(label: Label(name: "", colorHex: "#888888", icon: .none, number: 0, current: false, fullscreen: false)))
        p.contentView = h
        panels.append(p); hosts.append(h)
    }

    // MARK: CLI

    func state() -> [String: Any] {
        [
            "open": isOpen, "enabled": Settings.current.missionControlLabels, "detectMs": detectMs,
            "labels": slots.enumerated().map { i, s -> [String: Any] in
                let l = label(for: s)
                let f = panels[safe: i]?.frame ?? .zero
                return ["display": s.displayUUID, "index": s.index, "native": s.title, "name": l?.name ?? "", "current": l?.current ?? false,
                        "visible": panels[safe: i]?.isVisible ?? false,
                        "frame": ["x": f.minX, "y": f.minY, "w": f.width, "h": f.height],
                        "slot": ["x": s.center.x, "y": s.center.y, "w": s.size.width, "h": s.size.height]]
            },
        ]
    }

    private func registerCommands() {
        IPCServer.shared.register("mc state", help: "Mission Control label state") { _ in self.state() }
        IPCServer.shared.register("mc toggle", help: "open/close Mission Control") { _ in
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")); return true
        }
    }
}

struct MCLabelView: View {
    let label: MCLabels.Label
    var body: some View {
        let c = Color(hex: label.colorHex)
        HStack(spacing: 5) {
            if label.current { Circle().fill(Color.white).frame(width: 6, height: 6) }
            SpaceIconView(icon: label.icon, colorHex: "#FFFFFF", size: 12)
            Text(label.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(c.opacity(0.92)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(label.current ? 0.95 : 0), lineWidth: 1.5))
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small AX helpers.
enum AX {
    static func attr<T>(_ e: AXUIElement, _ a: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success else { return nil }
        return v as? T
    }
    static func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) ?? [] }
    static func identifier(_ e: AXUIElement) -> String { attr(e, kAXIdentifierAttribute) ?? "" }
    static func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) ?? "" }
    static func title(_ e: AXUIElement) -> String { attr(e, kAXTitleAttribute) ?? "" }
    static func position(_ e: AXUIElement) -> CGPoint? {
        guard let v: AXValue = attr(e, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero; return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }
    static func size(_ e: AXUIElement) -> CGSize? {
        guard let v: AXValue = attr(e, kAXSizeAttribute) else { return nil }
        var s = CGSize.zero; return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = position(e), let s = size(e) else { return nil }
        return CGRect(origin: p, size: s)
    }
}
