import AppKit
import SwiftUI
import SpacesCore

/// Drag tiling: drag a window by its title bar while holding the modifier (default ⌃) → a preview shows the
/// zone under the pointer (edges → halves, corners → quarters, top → maximize, bottom → thirds, middle → center);
/// release the mouse with the modifier still held → the window snaps there. Without the modifier the drag is normal.
final class DragTiling {
    static let shared = DragTiling()
    private let preview = TilePreview()
    private var buttonDown = false
    private var downAt: CGPoint = .zero
    private var window: AXUIElement?
    private var looked = false
    private(set) var zone: SnapAction?
    private var zoneScreen: NSScreen?
    private(set) var last: [String: Any] = [:]

    private var modifierFlag: CGEventFlags {
        switch Settings.current.dragTilingModifier {
        case "shift": return .maskShift
        case "alt", "option": return .maskAlternate
        case "cmd", "command": return .maskCommand
        default: return .maskControl
        }
    }

    func start() {
        EventTap.shared.add("drag-tiling") { [weak self] type, e in self?.handle(type, e); return false }
        IPCServer.shared.register("tiling state") { _ in self.state() }
        WindowsSettings.sections.append((order: 1, view: { AnyView(DragTilingSettings()) }))
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) {
        let p = e.location
        switch type {
        case .leftMouseDown:
            buttonDown = true; downAt = p; window = nil; looked = false; endPreview()
        case .leftMouseDragged, .flagsChanged:
            guard buttonDown, Settings.current.dragTilingEnabled, !MoveToSpaceBar.shared.isActive, !GridController.shared.isOpen else { endPreview(); return }
            let held = e.flags.contains(modifierFlag)
            if !held { endPreview(); return }
            let cur = type == .flagsChanged ? (CGEvent(source: nil)?.location ?? p) : p
            if hypot(cur.x - downAt.x, cur.y - downAt.y) < 4 { return }
            if !looked {
                looked = true
                if let wid = MoveToSpaceBar.shared.draggedWindow(at: downAt) ?? MoveToSpaceBar.shared.draggedWindow(at: cur) {
                    window = WindowEngine.shared.element(for: wid)
                }
            }
            guard window != nil, let scr = CGGeo.screen(at: cur) else { return }
            let vf = WindowEngine.visibleFrame(scr)
            let z = SnapMath.dragZone(cur, in: vf)
            if z != zone || scr != zoneScreen {
                zone = z; zoneScreen = scr
                preview.show(SnapMath.rect(z, in: vf))
            }
        case .leftMouseUp:
            buttonDown = false
            defer { window = nil; endPreview() }
            guard let w = window, let z = zone, let scr = zoneScreen, e.flags.contains(modifierFlag) else { return }
            // let the app finish its own drag first, then place the window
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                var r = WindowEngine.shared.snap(z, window: w, screen: scr, cycle: false)
                r["via"] = "drag"
                self.last = r
            }
            last = ["action": z.rawValue, "result": "pending"]
        default: break
        }
    }

    private func endPreview() {
        if zone != nil { preview.hide() }
        zone = nil; zoneScreen = nil
    }

    func state() -> [String: Any] {
        ["enabled": Settings.current.dragTilingEnabled, "modifier": Settings.current.dragTilingModifier, "buttonDown": buttonDown,
         "hasWindow": window != nil, "zone": zone?.rawValue ?? "", "preview": preview.isVisible ? WindowEngine.shared.rectDict(preview.cgFrame) : [:],
         "last": last]
    }
}

/// Translucent rectangle showing where the window will land.
final class TilePreview {
    private let panel: NSPanel
    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.title = "Spaces Tile Preview"
        panel.contentView = NSHostingView(rootView:
            RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 3))
                .padding(4))
    }
    var isVisible: Bool { panel.isVisible }
    var cgFrame: CGRect { CGGeo.toCG(panel.frame) }
    func show(_ cg: CGRect) {
        let h = CGGeo.primaryHeight
        panel.setFrame(NSRect(x: cg.minX, y: h - cg.maxY, width: cg.width, height: cg.height), display: true, animate: false)
        panel.orderFrontRegardless()
    }
    func hide() { panel.orderOut(nil) }
}

struct DragTilingSettings: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section("Snap & drag tiling") {
            SnapConflictBanner()
            Toggle("Drag tiling: hold a key while dragging a window to snap it to a zone", isOn: model.binding(\.dragTilingEnabled))
            Picker("Drag-tiling key", selection: model.binding(\.dragTilingModifier)) {
                ForEach(MoveToSpaceSettings.mods, id: \.0) { Text($0.1).tag($0.0) }
            }
            .disabled(!Settings.current.dragTilingEnabled)
            if Settings.current.dragTilingModifier == Settings.current.moveToSpaceModifier {
                Label("Same key as “Move window to another Space” — that bar wins.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.caption)
            }
            Text("Edges → halves · corners → quarters · top → maximize · bottom → thirds · middle → center. Snap shortcuts are in Shortcuts → Snap; pressing a half again cycles ½ → ⅔ → ⅓, center cycles half → full.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Warns when another window manager (e.g. Magnet) is running with overlapping shortcuts.
struct SnapConflictBanner: View {
    var body: some View {
        let apps = WindowEngine.conflictingApps
        if !apps.isEmpty {
            Label("\(apps.joined(separator: ", ")) is also running and uses the same snap keys — both apps will move the window. Quit it, or turn off its shortcuts (or change ours below).",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.caption)
        }
    }
}
