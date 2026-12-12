import AppKit
import SwiftUI
import SpacesCore

/// A floating bar of Space chips (all displays, grouped) at the top of a screen, just under the menu bar.
/// Shared by the hover strip and the move-window-to-Space bar. Geometry is computed here (not by SwiftUI) so hit-testing
/// from event taps and tests is exact.
final class SpaceChipBar: ObservableObject {
    struct Chip: Identifiable, Equatable {
        var id: String { uuid }
        let uuid: String
        let name: String
        let number: Int
        let colorHex: String
        let icon: SpaceIcon
        let current: Bool
        let displayUUID: String
        var rect: CGRect            // panel-local, top-left origin
    }

    static let chipW: CGFloat = 132, chipH: CGFloat = 36, gap: CGFloat = 6, groupGap: CGFloat = 20, pad: CGFloat = 8

    @Published private(set) var chips: [Chip] = []
    @Published var hovered: String?
    @Published var title: String = ""
    let name: String
    private var panel: NSPanel!

    init(name: String) {
        self.name = name
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .transient]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.title = "Spaces \(name)"
        p.contentView = NSHostingView(rootView: SpaceChipBarView(bar: self))
        panel = p
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var screenUUID: String? { panel.screen?.displayUUID }

    func setClickable(_ on: Bool) { panel.ignoresMouseEvents = !on }

    /// Rebuild chips from live Spaces and show at the top of `screen`.
    func show(on screen: NSScreen) {
        let sm = SpaceManager.shared
        var x = Self.pad
        var out: [Chip] = []
        let showFS = Settings.current.showFullscreenSpaces
        for (di, d) in sm.displays.enumerated() {
            let spaces = d.spaces.filter { !$0.isFullscreen || showFS }
            if spaces.isEmpty { continue }
            if di > 0 && !out.isEmpty { x += Self.groupGap - Self.gap }
            for s in spaces {
                let rec = sm.record(s.uuid)
                out.append(Chip(uuid: s.uuid, name: sm.name(for: s), number: s.globalIndex, colorHex: rec?.colorHex ?? "#888888",
                                icon: rec?.icon ?? .none, current: s.isCurrent, displayUUID: d.uuid,
                                rect: CGRect(x: x, y: Self.pad + (title.isEmpty ? 0 : 18), width: Self.chipW, height: Self.chipH)))
                x += Self.chipW + Self.gap
            }
        }
        chips = out
        let w = x - Self.gap + Self.pad
        let h = Self.chipH + Self.pad * 2 + (title.isEmpty ? 0 : 18)
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        let top = screen.frame.maxY - max(menuBar, 0) - 6
        let width = min(w, screen.frame.width - 20)
        panel.setFrame(NSRect(x: (screen.frame.midX - width / 2).rounded(), y: (top - h).rounded(), width: width, height: h), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil); hovered = nil }

    /// Chip under a global top-left point.
    func chip(atCG p: CGPoint) -> Chip? {
        guard isVisible else { return nil }
        let f = CGGeo.toCG(panel.frame)
        let local = CGPoint(x: p.x - f.minX, y: p.y - f.minY)
        return chips.first { $0.rect.insetBy(dx: -Self.gap / 2, dy: -6).contains(local) }
    }

    /// Chip frames in global top-left coords (CLI/tests).
    func globalChips() -> [[String: Any]] {
        let f = CGGeo.toCG(panel.frame)
        return chips.map { c in
            ["uuid": c.uuid, "name": c.name, "number": c.number, "current": c.current, "display": c.displayUUID,
             "x": f.minX + c.rect.midX, "y": f.minY + c.rect.midY]
        }
    }

    /// Area (CG coords) the pointer may roam without dismissing a hover-opened bar.
    func roamRect() -> CGRect { CGGeo.toCG(panel.frame).insetBy(dx: -40, dy: -40) }
}

struct SpaceChipBarView: View {
    @ObservedObject var bar: SpaceChipBar
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14).fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12))
            if !bar.title.isEmpty {
                Text(bar.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.leading, 12).padding(.top, 6)
            }
            ForEach(bar.chips) { c in
                chip(c).frame(width: c.rect.width, height: c.rect.height)
                    .offset(x: c.rect.minX, y: c.rect.minY)
            }
        }
    }

    func chip(_ c: SpaceChipBar.Chip) -> some View {
        let hov = bar.hovered == c.uuid
        let col = Color(hex: c.colorHex)
        return HStack(spacing: 6) {
            SpaceBadge(number: c.number, colorHex: c.colorHex, size: 18)
            SpaceIconView(icon: c.icon, colorHex: c.colorHex, size: 12)
            Text(c.name).font(.system(size: 12, weight: c.current ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(hov ? col.opacity(0.55) : col.opacity(c.current ? 0.22 : 0.10)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(hov ? col : (c.current ? col.opacity(0.7) : .clear), lineWidth: hov ? 2 : 1))
        .contentShape(Rectangle())
    }
}
