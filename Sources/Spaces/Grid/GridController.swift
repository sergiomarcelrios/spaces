import AppKit
import SwiftUI
import SpacesCore

/// Geometry shared by the grid, layouts and Smart arrange (global top-left coords).
enum GridGeometry {
    static var gap: CGFloat { CGFloat(Settings.current.gridPadding) }
    /// Area windows are placed in: the display's visible frame inset by the gap.
    static func area(_ s: NSScreen) -> CGRect { CGGeo.toCG(s.visibleFrame).insetBy(dx: gap, dy: gap) }
    static let circleR: CGFloat = 22, closeR: CGFloat = 12
    static func circle(_ cell: CGRect) -> CGRect { CGRect(x: cell.midX - circleR, y: cell.midY - circleR, width: circleR * 2, height: circleR * 2) }
    static func close(_ cell: CGRect) -> CGRect { CGRect(x: cell.maxX - 18 - closeR, y: cell.minY + 18 - closeR, width: closeR * 2, height: closeR * 2) }
}

enum GridMode: String { case place, edit }

/// Window grid: overlay over the current display. Place mode: drag a window onto a cell (1–9 while dragging
/// sends it to that cell, ⇧ on drop swaps with the cell's window), click a number circle to pick a window by name.
/// Edit mode (⌘ toggles): click a cell to split (⇧ other way), drag dividers, × removes. Toolbar: mode, Smart arrange (⌘↩),
/// Save as layout, layout picker, Pick-windows switch, close.
/// The panel never takes mouse events: every click is hit-tested here in the event tap against exact geometry.
final class GridModel: ObservableObject {
    struct Button: Identifiable { let id: String; let rect: CGRect }      // global CG
    struct PickItem: Identifiable { var id: CGWindowID { wid }; let wid: CGWindowID; let app: String; let title: String }

    @Published var displayUUID = ""
    @Published var frame: CGRect = .zero              // panel frame (global CG) = visible frame
    @Published var layout: SpaceLayout = SpaceLayout.builtIns[0]
    @Published var sourceID: String?                   // stored layout the working copy came from
    @Published var modified = false
    @Published var mode: GridMode = .place
    @Published var dragCell: String?                   // highlighted while a window is dragged over it
    @Published var pickerCell: String?
    @Published var pickerQuery = ""
    @Published var pickerIndex = 0
    @Published var pickerAll: [PickItem] = []
    @Published var menuOpen = false
    @Published var toast = ""
    @Published var pressed: String?
    @Published var tour: Int?                          // grid spotlight tour step (GridTour.swift)

    var area: CGRect { frame.insetBy(dx: GridGeometry.gap, dy: GridGeometry.gap) }
    var cells: [PlacedCell] { LayoutMath.cells(layout.root, in: area, gap: GridGeometry.gap) }
    var dividers: [LayoutDivider] { LayoutMath.dividers(layout.root, in: area, gap: GridGeometry.gap, hit: max(GridGeometry.gap + 6, 12)) }

    // toolbar
    static let tbH: CGFloat = 40
    static let tbItems: [(String, CGFloat)] = [("mode-place", 76), ("mode-edit", 76), ("arrange", 150), ("save", 130), ("layouts", 190), ("pick", 130), ("close", 34)]
    var toolbar: CGRect {
        let w = Self.tbItems.reduce(0) { $0 + $1.1 } + CGFloat(Self.tbItems.count - 1) * 6 + 16
        return CGRect(x: (frame.midX - w / 2).rounded(), y: frame.minY + 12, width: w, height: Self.tbH)
    }
    var buttons: [Button] {
        var x = toolbar.minX + 8
        return Self.tbItems.map { (id, w) in defer { x += w + 6 }; return Button(id: id, rect: CGRect(x: x, y: toolbar.minY + 5, width: w, height: Self.tbH - 10)) }
    }
    // layout menu under the layouts button
    static let menuRowH: CGFloat = 28
    var menuItems: [(layout: SpaceLayout, rect: CGRect)] {
        guard let b = buttons.first(where: { $0.id == "layouts" }) else { return [] }
        return LayoutStore.shared.all.enumerated().map { i, l in
            (l, CGRect(x: b.rect.minX, y: toolbar.maxY + 6 + 6 + CGFloat(i) * Self.menuRowH, width: 240, height: Self.menuRowH))
        }
    }
    var menuRect: CGRect {
        guard let f = menuItems.first?.rect, let l = menuItems.last?.rect else { return .null }
        return CGRect(x: f.minX - 6, y: f.minY - 6, width: f.width + 12, height: l.maxY - f.minY + 12)
    }
    // picker under a number circle
    static let pickW: CGFloat = 340, pickHeadH: CGFloat = 34, pickRowH: CGFloat = 26, pickMax = 8
    var pickerItems: [PickItem] {
        Array(FuzzySearch.filter(pickerAll, query: pickerQuery) { "\($0.app) \($0.title)" }.prefix(Self.pickMax))
    }
    var pickerRect: CGRect {
        guard let id = pickerCell, let c = cells.first(where: { $0.id == id }) else { return .null }
        let h = Self.pickHeadH + CGFloat(max(pickerItems.count, 1)) * Self.pickRowH + 8
        var r = CGRect(x: c.rect.midX - Self.pickW / 2, y: GridGeometry.circle(c.rect).maxY + 8, width: Self.pickW, height: h)
        r.origin.x = min(max(r.minX, frame.minX + 8), frame.maxX - r.width - 8)
        r.origin.y = min(r.minY, frame.maxY - r.height - 8)
        return r
    }
    func pickerRow(_ i: Int) -> CGRect {
        let r = pickerRect
        return CGRect(x: r.minX + 4, y: r.minY + Self.pickHeadH + CGFloat(i) * Self.pickRowH, width: r.width - 8, height: Self.pickRowH)
    }
}

final class GridController {
    static let shared = GridController()
    let model = GridModel()
    private var panel: NSPanel!
    var isOpen: Bool { panel?.isVisible ?? false }
    /// Smart arrange hook (phase 7 installs the learning arranger); default = plain layout apply.
    var smartArrange: ((SpaceLayout, String) -> Void)? = nil
    /// User put a window into a cell (window, cell id, layout id) — Smart arrange learns from it.
    var onPlaced: ((CGWindowID, String, String) -> Void)? = nil
    private(set) var last: [String: Any] = [:]

    // drag / click state
    private var downAt: CGPoint = .zero
    private var dragWID: CGWindowID?
    private var dragOrig: CGRect = .zero
    private var forcedCell: Int?
    private var editDown: (cell: String?, close: String?, divider: LayoutDivider?)?
    private var cmdDown = false, cmdUsed = false

    func start() {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.title = "Spaces Grid"
        p.contentView = NSHostingView(rootView: GridView(m: model))
        panel = p
        EventTap.shared.add("grid") { [weak self] t, e in self?.handle(t, e) ?? false }
        Shortcuts.bind(.openGrid) { [weak self] in self?.toggle() }
        NotificationCenter.default.addObserver(forName: .currentSpaceChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.close("space-changed")
        }
        registerCommands()
        registerTourCommands()
    }

    // MARK: open / close

    func toggle() { isOpen ? close("toggle") : open() }

    func open(on screen: NSScreen? = nil) {
        guard let s = screen ?? NSScreen.underMouse ?? NSScreen.main, let uuid = s.displayUUID else { return }
        HoverStrip.shared.hide()
        SpaceManager.shared.refresh()
        let l = LayoutStore.shared.layout(forDisplay: uuid)
        model.displayUUID = uuid
        model.frame = CGGeo.toCG(s.visibleFrame)
        model.layout = l; model.sourceID = l.id; model.modified = false
        model.mode = .place; model.dragCell = nil; model.pickerCell = nil; model.menuOpen = false; model.toast = ""
        let f = s.visibleFrame
        panel.setFrame(f, display: true)
        panel.orderFrontRegardless()
        last = ["action": "open", "display": uuid]
        Log.info("grid: open on \(uuid.prefix(8)) layout \(l.name)")
        if !Settings.current.gridTourDone && model.tour == nil { startTour() }   // first run
    }

    func close(_ why: String) {
        panel.orderOut(nil)
        if model.tour != nil { endTour(completed: false) }
        model.pickerCell = nil; model.menuOpen = false; model.dragCell = nil
        dragWID = nil; editDown = nil
        last = ["action": "close", "reason": why]
    }

    func setMode(_ m: GridMode) { model.mode = m; model.pickerCell = nil; model.menuOpen = false }

    // MARK: actions

    func select(_ l: SpaceLayout) { model.layout = l; model.sourceID = l.id; model.modified = false; model.menuOpen = false; flash("Layout: \(l.name)") }

    func saveAsLayout(_ name: String? = nil) -> SpaceLayout {
        let space = SpaceManager.shared.current(onDisplay: model.displayUUID)
        let base = name ?? "\(space.map { SpaceManager.shared.name(for: $0) } ?? "Grid") layout"
        let l = SpaceLayout(name: LayoutStore.shared.uniqueName(base), root: model.layout.root)
        LayoutStore.shared.save(l)
        if let space { SpaceManager.shared.update(space.uuid) { $0.layoutID = l.id } }   // the Space uses what it saved
        model.layout = l; model.sourceID = l.id; model.modified = false
        flash("Saved as “\(l.name)”")
        last = ["action": "save", "layout": l.id, "name": l.name]
        return l
    }

    func arrange() {
        let l = model.layout, d = model.displayUUID
        DispatchQueue.main.async {
            if let sa = self.smartArrange { sa(l, d) } else { LayoutStore.shared.apply(l, display: d) }
        }
        last = ["action": "arrange", "layout": l.id]
        flash("Arranged")
    }

    func split(_ cellID: String, other: Bool) {
        guard let c = model.cells.first(where: { $0.id == cellID }) else { return }
        let ax = LayoutMath.naturalAxis(for: c.rect)
        var root = model.layout.root
        LayoutMath.split(&root, cell: cellID, axis: other ? ax.other : ax)
        model.layout.root = root; model.modified = true
        last = ["action": "split", "cell": cellID, "axis": (other ? ax.other : ax).rawValue]
    }

    func remove(_ cellID: String) {
        var root = model.layout.root
        if LayoutMath.remove(&root, cell: cellID) { model.layout.root = root; model.modified = true; last = ["action": "remove", "cell": cellID] }
    }

    func openPicker(_ cellID: String) {
        model.pickerAll = ScreenWindows.list(display: model.displayUUID).map { .init(wid: $0.wid, app: $0.app, title: $0.title) }
        model.pickerQuery = ""; model.pickerIndex = 0; model.pickerCell = cellID; model.menuOpen = false
        last = ["action": "picker", "cell": cellID]
    }

    func pick(_ item: GridModel.PickItem) {
        guard let id = model.pickerCell, let c = model.cells.first(where: { $0.id == id }) else { return }
        model.pickerCell = nil
        ScreenWindows.place(item.wid, in: c.rect)
        onPlaced?(item.wid, c.id, model.layout.id)
        last = ["action": "placed", "via": "picker", "wid": Int(item.wid), "cell": c.number]
    }

    /// Window currently filling a cell (frontmost match), excluding `except`.
    func occupant(of c: PlacedCell, except: CGWindowID?) -> ScreenWindow? {
        ScreenWindows.list(display: model.displayUUID).first { w in
            w.wid != except && c.rect.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) &&
                w.frame.intersection(c.rect).area >= 0.7 * c.rect.area
        }
    }

    func drop(_ wid: CGWindowID, on c: PlacedCell, swap: Bool, from orig: CGRect) {
        var swapped: CGWindowID?
        if swap, let o = occupant(of: c, except: wid) {
            // the occupant takes the dragged window's old cell (or its old frame if it wasn't in one)
            let src = model.cells.first { $0.rect.contains(CGPoint(x: orig.midX, y: orig.midY)) && orig.intersection($0.rect).area >= 0.7 * $0.rect.area }
            ScreenWindows.place(o.wid, in: src?.rect ?? orig)
            swapped = o.wid
            if let src { onPlaced?(o.wid, src.id, model.layout.id) }
        }
        ScreenWindows.place(wid, in: c.rect)
        onPlaced?(wid, c.id, model.layout.id)
        last = ["action": "placed", "via": "drag", "wid": Int(wid), "cell": c.number, "swapped": Int(swapped ?? 0)]
        Log.info("grid: window \(wid) → cell \(c.number)\(swapped.map { " (swapped with \($0))" } ?? "")")
    }

    private func flash(_ s: String) {
        model.toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.model.toast == s { self?.model.toast = "" } }
    }

    // MARK: events

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        guard isOpen else { return false }
        if let r = tourHandle(type, e) { return r }
        let p = e.location
        let m = model
        switch type {
        case .flagsChanged:
            let cmd = e.flags.contains(.maskCommand)
            if cmd && !cmdDown { cmdDown = true; cmdUsed = false }
            else if !cmd && cmdDown {
                cmdDown = false
                if !cmdUsed && dragWID == nil { setMode(m.mode == .place ? .edit : .place); last = ["action": "mode", "mode": m.mode.rawValue] }
            }
            return false

        case .keyDown:
            if cmdDown { cmdUsed = true }
            let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
            let chars = NSEvent(cgEvent: e)?.charactersIgnoringModifiers ?? ""
            if m.pickerCell != nil { return pickerKey(code, NSEvent(cgEvent: e)?.characters ?? chars, e.flags) }
            if code == 53 { if m.menuOpen { m.menuOpen = false } else { close("esc") }; return true }
            if code == 36 && e.flags.contains(.maskCommand) { arrange(); return true }
            if dragWID != nil, let n = Int(chars), n >= 1, n <= m.cells.count {
                forcedCell = n
                m.dragCell = m.cells[n - 1].id
                ScreenWindows.place(dragWID!, in: m.cells[n - 1].rect)
                last = ["action": "placed", "via": "number", "wid": Int(dragWID!), "cell": n]
                return true
            }
            return false

        case .leftMouseDown:
            if cmdDown { cmdUsed = true }
            if m.pickerCell != nil {
                if m.pickerRect.contains(p) {
                    if let i = m.pickerItems.indices.first(where: { m.pickerRow($0).contains(p) }) { pick(m.pickerItems[i]) }
                    return true
                }
                m.pickerCell = nil      // click elsewhere closes it and is handled normally (e.g. another circle)
            }
            if m.menuOpen {
                if let it = m.menuItems.first(where: { $0.rect.contains(p) }) { select(it.layout); return true }
                m.menuOpen = false
                if m.menuRect.contains(p) || m.toolbar.contains(p) { return true }
            }
            if m.toolbar.contains(p) { m.pressed = m.buttons.first { $0.rect.contains(p) }?.id ?? "bar"; return true }
            if m.mode == .edit {
                guard m.frame.contains(p) else { return false }
                if let c = m.cells.first(where: { GridGeometry.close($0.rect).contains(p) }), m.cells.count > 1 { editDown = (nil, c.id, nil) }
                else if let d = m.dividers.first(where: { $0.rect.contains(p) }) { editDown = (nil, nil, d) }
                else { editDown = (m.cells.first { $0.rect.insetBy(dx: -GridGeometry.gap / 2, dy: -GridGeometry.gap / 2).contains(p) }?.id, nil, nil) }
                downAt = p
                return true
            }
            // place mode
            if Settings.current.gridShowNumbers, Settings.current.pickWindows,
               let c = m.cells.first(where: { GridGeometry.circle($0.rect).contains(p) }) {
                openPicker(c.id); return true
            }
            downAt = p; forcedCell = nil
            dragWID = MoveToSpaceBar.shared.draggedWindow(at: p)
            if let w = dragWID, let only = ScreenWindows.testOnly, !only.contains(w) { dragWID = nil }   // tests never move other windows
            dragOrig = dragWID.flatMap { WindowEngine.shared.element(for: $0) }.flatMap { AX.frame($0) } ?? .zero
            return false

        case .leftMouseDragged:
            if let d = editDown?.divider {
                let f = d.axis == .columns ? Double((p.x - d.span.minX) / d.span.width) : Double((p.y - d.span.minY) / d.span.height)
                var root = m.layout.root
                LayoutMath.setDivider(&root, path: d.path, index: d.index, fraction: f)
                m.layout.root = root; m.modified = true
                return true
            }
            if m.mode == .edit { return m.frame.contains(downAt) }
            if m.pressed != nil { return true }
            if dragWID != nil, forcedCell == nil, hypot(p.x - downAt.x, p.y - downAt.y) > 4 {
                m.dragCell = m.cells.first { $0.rect.contains(p) }?.id
            }
            return false

        case .leftMouseUp:
            if let b = m.pressed {
                m.pressed = nil
                if m.buttons.first(where: { $0.rect.contains(p) })?.id == b { button(b) }
                return true
            }
            if let ed = editDown {
                editDown = nil
                if let id = ed.close { if GridGeometry.close(m.cells.first { $0.id == id }?.rect ?? .null).contains(p) { remove(id) } }
                else if ed.divider != nil { last = ["action": "divider", "path": ed.divider!.path, "index": ed.divider!.index] }
                else if let id = ed.cell, hypot(p.x - downAt.x, p.y - downAt.y) < 6 { split(id, other: e.flags.contains(.maskShift)) }
                return true
            }
            if m.mode == .edit { return m.frame.contains(p) }
            if let w = dragWID {
                dragWID = nil
                let moved = hypot(p.x - downAt.x, p.y - downAt.y) > 4
                let target = forcedCell.map { m.cells[$0 - 1] } ?? (moved ? m.cells.first { $0.rect.contains(p) } : nil)
                m.dragCell = nil
                let swap = e.flags.contains(.maskShift), orig = dragOrig
                forcedCell = nil
                if let t = target {
                    // let the app finish its own drag first
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.drop(w, on: t, swap: swap, from: orig) }
                }
            }
            return false

        default:
            return false
        }
    }

    private func button(_ id: String) {
        switch id {
        case "mode-place": setMode(.place)
        case "mode-edit": setMode(.edit)
        case "arrange": arrange()
        case "save": _ = saveAsLayout()
        case "layouts": model.menuOpen.toggle(); model.pickerCell = nil
        case "pick": var s = Settings.current; s.pickWindows.toggle(); Settings.current = s; model.objectWillChange.send()
        case "close": close("button")
        default: break
        }
        if id != "close" { last["button"] = id }
    }

    private func pickerKey(_ code: Int, _ chars: String, _ flags: CGEventFlags) -> Bool {
        let m = model
        switch code {
        case 53: m.pickerCell = nil
        case 36, 76: let items = m.pickerItems; if items.indices.contains(m.pickerIndex) { pick(items[m.pickerIndex]) }
        case 125: m.pickerIndex = min(m.pickerIndex + 1, max(m.pickerItems.count - 1, 0))
        case 126: m.pickerIndex = max(m.pickerIndex - 1, 0)
        case 51: if !m.pickerQuery.isEmpty { m.pickerQuery.removeLast() }; m.pickerIndex = 0
        default:
            if flags.intersection([.maskCommand, .maskControl]).isEmpty, let ch = chars.first, !ch.isNewline,
               ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                m.pickerQuery.append(contentsOf: chars)
                m.pickerIndex = 0
            }
        }
        return true
    }

    // MARK: CLI

    func state() -> [String: Any] {
        let m = model, r = WindowEngine.shared.rectDict
        return ["open": isOpen, "display": m.displayUUID, "mode": m.mode.rawValue, "layout": ["id": m.layout.id, "name": m.layout.name],
                "source": m.sourceID ?? "", "modified": m.modified, "pickWindows": Settings.current.pickWindows,
                "cells": m.cells.map { c in ["id": c.id, "number": c.number, "app": c.app ?? "", "rect": r(c.rect),
                                             "circle": r(GridGeometry.circle(c.rect)), "close": r(GridGeometry.close(c.rect))] as [String: Any] },
                "dividers": m.dividers.map { ["path": $0.path, "index": $0.index, "axis": $0.axis.rawValue, "rect": r($0.rect)] as [String: Any] },
                "buttons": Dictionary(uniqueKeysWithValues: m.buttons.map { ($0.id, r($0.rect)) }),
                "toolbar": r(m.toolbar), "frame": r(m.frame), "dragCell": m.dragCell ?? "", "toast": m.toast,
                "menu": m.menuOpen ? m.menuItems.map { ["name": $0.layout.name, "id": $0.layout.id, "rect": r($0.rect)] as [String: Any] } : [],
                "picker": m.pickerCell == nil ? [:] : ["cell": m.pickerCell!, "query": m.pickerQuery, "index": m.pickerIndex, "rect": r(m.pickerRect),
                                                       "items": m.pickerItems.enumerated().map { i, it in ["wid": Int(it.wid), "app": it.app, "title": it.title, "rect": r(m.pickerRow(i))] as [String: Any] }],
                "last": last]
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("grid open", help: "grid open [display] — show the grid") { a in
            let s = a.first.flatMap { SpaceManager.shared.resolveDisplay($0) }.flatMap { SpaceManager.shared.screen(forDisplay: $0) }
            self.open(on: s); return self.state()
        }
        ipc.register("grid close") { _ in self.close("cli"); return self.state() }
        ipc.register("grid state") { _ in self.state() }
        ipc.register("grid mode", help: "grid mode place|edit") { a in self.setMode(try arg(a, 0, "mode") == "edit" ? .edit : .place); return self.state() }
        ipc.register("grid select", help: "grid select <layout>") { a in
            guard let l = LayoutStore.shared.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            self.select(l); return self.state()
        }
        ipc.register("grid save", help: "grid save [name] — save the on-screen grid as a layout") { a in
            let l = self.saveAsLayout(a.isEmpty ? nil : a.joined(separator: " ")); return ["id": l.id, "name": l.name]
        }
        ipc.register("grid split", help: "grid split <cell#> [other]") { a in
            let n = try argInt(a, 0, "cell"); guard n >= 1, n <= self.model.cells.count else { throw IPCServer.CommandError("no such cell") }
            self.split(self.model.cells[n - 1].id, other: a.count > 1); return self.state()
        }
        ipc.register("grid remove", help: "grid remove <cell#>") { a in
            let n = try argInt(a, 0, "cell"); guard n >= 1, n <= self.model.cells.count else { throw IPCServer.CommandError("no such cell") }
            self.remove(self.model.cells[n - 1].id); return self.state()
        }
    }
}

extension SpaceManager {
    /// Display by uuid / uuid prefix / 1-based left→right number / "main".
    func resolveDisplay(_ ref: String) -> String? {
        let order = WindowEngine.orderedScreens.compactMap(\.displayUUID)
        if ref == "main" { return NSScreen.primary?.displayUUID }
        if let n = Int(ref), n >= 1, n <= order.count { return order[n - 1] }
        return order.first { $0 == ref || $0.hasPrefix(ref) }
    }
}

// MARK: - View

struct GridView: View {
    @ObservedObject var m: GridModel
    var color: Color { Color(hex: Settings.current.gridColorHex) }
    func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -m.frame.minX, dy: -m.frame.minY) }

    var body: some View {
        let lw = CGFloat(Settings.current.gridLineWidth)
        ZStack(alignment: .topLeading) {
            Color.black.opacity(m.mode == .edit ? 0.22 : 0.12)
            ForEach(m.cells, id: \.id) { c in
                let r = local(c.rect), hot = m.dragCell == c.id
                RoundedRectangle(cornerRadius: 10)
                    .fill(color.opacity(hot ? 0.30 : (m.mode == .edit ? 0.10 : 0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(hot ? 1 : 0.85), lineWidth: hot ? lw + 2 : lw))
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                if Settings.current.gridShowNumbers {
                    let cr = local(GridGeometry.circle(c.rect))
                    ZStack {
                        Circle().fill(color.opacity(hot ? 1 : 0.85))
                        Text("\(c.number)").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(Color.label(onHex: Settings.current.gridColorHex))
                    }
                    .frame(width: cr.width, height: cr.height).offset(x: cr.minX, y: cr.minY)
                    if let app = c.app {
                        Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: app).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? app)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(.black.opacity(0.45)))
                            .frame(width: 220).offset(x: r.midX - 110, y: cr.maxY + 8)
                    }
                }
                if m.mode == .edit && m.cells.count > 1 {
                    let x = local(GridGeometry.close(c.rect))
                    ZStack { Circle().fill(.black.opacity(0.55)); Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                        .frame(width: x.width, height: x.height).offset(x: x.minX, y: x.minY)
                }
            }
            if m.mode == .edit {
                ForEach(Array(m.dividers.enumerated()), id: \.offset) { _, d in
                    let r = local(d.rect)
                    Capsule().fill(color).frame(width: d.axis == .columns ? 6 : 44, height: d.axis == .columns ? 44 : 6)
                        .offset(x: r.midX - (d.axis == .columns ? 3 : 22), y: r.midY - (d.axis == .columns ? 22 : 3))
                }
            }
            toolbar
            hint
            if m.menuOpen { menu }
            if m.pickerCell != nil { picker }
            GridTourOverlay(m: m)
            if !m.toast.isEmpty {
                Text(m.toast).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(.regularMaterial))
                    .frame(width: m.frame.width).offset(y: local(m.toolbar).maxY + 12)
            }
        }
        .frame(width: m.frame.width, height: m.frame.height, alignment: .topLeading)
    }

    var toolbar: some View {
        let tb = local(m.toolbar)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12).fill(.regularMaterial).frame(width: tb.width, height: tb.height)
            ForEach(m.buttons) { b in
                let r = b.rect.offsetBy(dx: -m.toolbar.minX, dy: -m.toolbar.minY)
                tbButton(b.id).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .offset(x: tb.minX, y: tb.minY)
    }

    @ViewBuilder func tbButton(_ id: String) -> some View {
        let pressed = m.pressed == id
        switch id {
        case "mode-place", "mode-edit":
            let on = (id == "mode-place") == (m.mode == .place)
            Text(id == "mode-place" ? "Place" : "Edit").font(.system(size: 12, weight: on ? .bold : .regular))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.accentColor.opacity(0.85) : Color.primary.opacity(pressed ? 0.15 : 0.06)))
                .foregroundStyle(on ? Color.white : Color.primary)
        case "arrange":
            Label("Smart arrange ⌘↩", systemImage: "wand.and.stars").font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.purple.opacity(pressed ? 1 : 0.85))).foregroundStyle(.white)
        case "save":
            Label("Save as layout", systemImage: "square.and.arrow.down").font(.system(size: 12))
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(pressed ? 0.15 : 0.06)))
        case "layouts":
            HStack(spacing: 4) {
                Image(systemName: "rectangle.split.3x1")
                Text(m.layout.name + (m.modified ? " •" : "")).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(pressed || m.menuOpen ? 0.15 : 0.06)))
        case "pick":
            HStack(spacing: 6) {
                Text("Pick windows").font(.system(size: 12))
                Capsule().fill(Settings.current.pickWindows ? Color.green : Color.primary.opacity(0.25)).frame(width: 26, height: 15)
                    .overlay(Circle().fill(.white).frame(width: 11).offset(x: Settings.current.pickWindows ? 5.5 : -5.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(pressed ? 0.15 : 0.06)))
        default:
            Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(pressed ? 0.15 : 0.06)))
        }
    }

    var hint: some View {
        let t = m.mode == .place
            ? "Drag a window onto a cell · 1–9 while dragging sends it there · ⇧ on drop swaps\(Settings.current.pickWindows ? " · click a number to pick a window" : "") · ⌘ Edit · Esc closes"
            : "Click a cell to split (⇧ the other way) · drag dividers · × removes a cell · ⌘ Place · Esc closes"
        return Text(t).font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(.regularMaterial))
            .frame(width: m.frame.width).offset(y: m.frame.height - 52)
    }

    var menu: some View {
        let mr = local(m.menuRect)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10).fill(.regularMaterial).frame(width: mr.width, height: mr.height)
            ForEach(Array(m.menuItems.enumerated()), id: \.offset) { _, it in
                let r = it.rect.offsetBy(dx: -m.menuRect.minX, dy: -m.menuRect.minY)
                HStack {
                    Image(systemName: it.layout.id == m.sourceID ? "checkmark" : "").frame(width: 14)
                    Text(it.layout.name).font(.system(size: 13)); Spacer()
                    Text("\(LayoutMath.count(it.layout.root))").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .offset(x: mr.minX, y: mr.minY)
    }

    var picker: some View {
        let pr = local(m.pickerRect), items = m.pickerItems
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10).fill(.regularMaterial).frame(width: pr.width, height: pr.height)
                .shadow(radius: 8)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(m.pickerQuery.isEmpty ? "Type to filter windows…" : m.pickerQuery)
                    .foregroundStyle(m.pickerQuery.isEmpty ? .secondary : .primary)
                Spacer()
            }
            .font(.system(size: 13)).padding(.horizontal, 10).frame(width: pr.width, height: GridModel.pickHeadH)
            if items.isEmpty {
                Text("No matching windows").font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.leading, 12).offset(y: GridModel.pickHeadH + 4)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                let r = m.pickerRow(i).offsetBy(dx: -m.pickerRect.minX, dy: -m.pickerRect.minY)
                HStack(spacing: 6) {
                    Text(it.app).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(it.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8).frame(width: r.width, height: r.height)
                .background(RoundedRectangle(cornerRadius: 6).fill(i == m.pickerIndex ? Color.accentColor.opacity(0.35) : .clear))
                .offset(x: r.minX, y: r.minY)
            }
        }
        .offset(x: pr.minX, y: pr.minY)
    }
}
