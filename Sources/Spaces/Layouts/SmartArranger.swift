import AppKit
import SwiftUI
import SpacesCore

/// Smart arrange: assigned apps → learned cells → front-to-back into the biggest cells; press again =
/// next arrangement; learns from the user's own grid placements and swaps; swap buttons after arranging;
/// "Arrange current window"; Quick Switcher Windows tab; per-Space layout picker.
final class SmartArranger {
    static let shared = SmartArranger()
    /// bundle → "layout/cell" → count
    let learned = Persisted<SmartArrange.Learned>("learned.json", default: [:])
    private struct CycleKey: Equatable { let space: String; let layout: String; let wins: [CGWindowID] }
    private var lastKey: CycleKey?
    private var lastK = 0
    private var lastFrames: [CGWindowID: CGRect] = [:]
    var last: [String: Any] = [:]

    func start() {
        GridController.shared.smartArrange = { [weak self] l, d in self?.arrange(layout: l, display: d) }
        GridController.shared.onPlaced = { [weak self] wid, cell, layout in self?.learn(wid, cell: cell, layout: layout) }
        Shortcuts.bind(.smartArrange) { [weak self] in self?.arrange(display: self?.activeDisplay() ?? "") }
        Shortcuts.bind(.arrangeCurrentWindow) { [weak self] in self?.arrangeCurrent() }
        // menu bar entries: Open grid, Smart arrange — right after Quick Switcher
        StatusMenu.actionSections.append({ m in
            let g = ClosureMenuItem(title: "Open Grid") { GridController.shared.open() }
            g.toolTip = Shortcuts.hotkey(.openGrid)?.display
            m.addItem(g)
            let a = ClosureMenuItem(title: "Smart Arrange") { SmartArranger.shared.arrange(display: SmartArranger.shared.activeDisplay()) }
            a.toolTip = Shortcuts.hotkey(.smartArrange)?.display
            m.addItem(a)
        })
        QuickSwitcher.windowActions = { [weak self] in self?.qsActions() ?? [] }
        SpacePageSections.sections.append((order: 20, view: { AnyView(SpaceLayoutSection(uuid: $0)) }))
        SwapButtons.shared.start()
        registerCommands()
    }

    /// Display of the focused window, else under the pointer.
    func activeDisplay() -> String {
        if let el = WindowEngine.shared.focusedWindow(), let f = AX.frame(el), let s = WindowEngine.screen(for: f), let u = s.displayUUID { return u }
        return NSScreen.underMouse?.displayUUID ?? SpaceManager.shared.activeDisplayUUID
    }

    // MARK: learning

    func learn(_ wid: CGWindowID, cell: String, layout: String) {
        guard let b = ScreenWindows.bundle(of: wid), !b.isEmpty else { return }
        learned.value[b, default: [:]][SmartArrange.key(layout, cell), default: 0] += 1
        Log.info("arrange: learned \(b) → \(layout)/\(cell)")
    }

    // MARK: arrange

    /// Arrange the current Space's windows on `display` into `layout` (default: the Space's layout). Pressing again
    /// while nothing moved gives the next arrangement.
    @discardableResult
    func arrange(layout lIn: SpaceLayout? = nil, display d: String, swapButtons: Bool = true) -> [String: Any] {
        guard let scr = SpaceManager.shared.screen(forDisplay: d) else { return [:] }
        SpaceManager.shared.refresh()
        let l = lIn ?? LayoutStore.shared.layout(forDisplay: d)
        let cells = LayoutMath.cells(l.root, in: GridGeometry.area(scr), gap: GridGeometry.gap)
        let wins = ScreenWindows.list(display: d)
        let space = SpaceManager.shared.current(onDisplay: d)?.uuid ?? d
        let key = CycleKey(space: space, layout: l.id, wins: wins.map(\.wid).sorted())
        let unchanged = key == lastKey && wins.allSatisfy { w in lastFrames[w.wid].map { near($0, w.frame) } ?? false }
        let k = unchanged ? lastK + 1 : 0
        let slots = cells.map { SmartArrange.Slot(id: $0.id, number: $0.number, area: Double($0.rect.area), app: $0.app) }
        let ws = wins.enumerated().map { SmartArrange.Win(id: $1.wid, bundle: $1.bundleID, rank: $0) }
        let r = SmartArrange.arrange(slots: slots, windows: ws, learned: learned.value, layoutID: l.id, cycle: k)
        let byID = Dictionary(uniqueKeysWithValues: cells.map { ($0.id, $0) })
        var frames: [CGWindowID: CGRect] = [:]
        var numbers: [String: Int] = [:]
        // stacked extras first, so the windows that own their cells end up placed last
        for w in ws.reversed() {
            guard let cid = r.placement[w.id], let c = byID[cid] else { continue }
            frames[w.id] = ScreenWindows.place(w.id, in: c.rect) ?? c.rect
            numbers[String(w.id)] = c.number
        }
        lastKey = key; lastK = k % max(r.cycleLength, 1); lastFrames = frames
        if swapButtons {
            let owners = Dictionary(r.placement.filter { !r.stacked.contains($0.key) }.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            SwapButtons.shared.show(cells: cells, owners: owners, layout: l.id)
        }
        last = ["action": "arrange", "layout": l.id, "display": d, "cycle": k % max(r.cycleLength, 1), "cycleLength": r.cycleLength,
                "placement": numbers, "fixed": r.fixed.map { Int($0) }.sorted(), "stacked": r.stacked.map { Int($0) }.sorted()]
        Log.info("arrange: \(l.name) on \(d.prefix(8)) cycle \(k % max(r.cycleLength, 1)) → \(numbers.count) windows")
        return last
    }

    private func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 6 && abs(a.minY - b.minY) < 6 && abs(a.width - b.width) < 6 && abs(a.height - b.height) < 6
    }

    /// Place the frontmost window into its assigned / learned / best free cell of its display's layout.
    @discardableResult
    func arrangeCurrent() -> [String: Any] {
        guard let el = WindowEngine.shared.focusedWindow(), let wid = PrivateAPI.windowID(of: el), let f = AX.frame(el),
              let scr = WindowEngine.screen(for: f), let d = scr.displayUUID else { NSSound.beep(); return ["error": "no focused window"] }
        let l = LayoutStore.shared.layout(forDisplay: d)
        let cells = LayoutMath.cells(l.root, in: GridGeometry.area(scr), gap: GridGeometry.gap)
        let others = ScreenWindows.list(display: d).filter { $0.wid != wid }
        let occupied = Set(cells.filter { c in others.contains { $0.frame.intersection(c.rect).area >= 0.7 * c.rect.area } }.map { $0.id })
        let me = SmartArrange.Win(id: wid, bundle: ScreenWindows.bundle(of: wid) ?? "", rank: 0)
        let slots = cells.map { SmartArrange.Slot(id: $0.id, number: $0.number, area: Double($0.rect.area), app: $0.app) }
        guard let cid = SmartArrange.bestSlot(for: me, slots: slots, occupied: occupied, learned: learned.value, layoutID: l.id),
              let c = cells.first(where: { $0.id == cid }) else { return [:] }
        ScreenWindows.place(wid, in: c.rect)
        last = ["action": "arrange-current", "wid": Int(wid), "cell": c.number, "layout": l.id]
        return last
    }

    // MARK: Quick Switcher Windows tab

    func qsActions() -> [QSAction] {
        let qs = QuickSwitcher.shared
        func display() -> String { qs.shownDisplay.isEmpty ? (NSScreen.underMouse?.displayUUID ?? "") : qs.shownDisplay }
        return [
            QSAction(id: "smart-arrange", title: "Smart arrange", subtitle: "Arrange this Space's windows into its layout",
                     symbol: "wand.and.stars", tint: .purple, items: { [weak self] in self?.smartPage(display()) ?? [] }),
            QSAction(id: "manual-arrange", title: "Manually arrange", subtitle: "Open the grid",
                     symbol: "square.grid.2x2", run: { GridController.shared.open(on: SpaceManager.shared.screen(forDisplay: display())) }),
            QSAction(id: "arrange-current", title: "Arrange current window", subtitle: "Put the front window in its best cell",
                     symbol: "macwindow", run: { [weak self] in
                         // wait for focus to return to the previous app
                         DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.arrangeCurrent() }
                     }),
        ]
    }

    func smartPage(_ d: String) -> [QSPageItem] {
        let ls = LayoutStore.shared
        let space = SpaceManager.shared.current(onDisplay: d)
        let current = ls.layout(forDisplay: d)
        let own = space.flatMap { SpaceManager.shared.record($0.uuid)?.layoutID }
        var items: [QSPageItem] = [
            QSPageItem(id: "arrange-now", title: "Arrange now", subtitle: "Layout: \(current.name)", symbol: "wand.and.stars", tint: .purple) { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.arrange(display: d) }
            },
            QSPageItem(id: "save-layout", title: "Save as layout", subtitle: "Save what's on screen as this Space's layout", symbol: "square.and.arrow.down") { [weak self] in
                self?.saveFromScreen(display: d)
            },
        ]
        for l in ls.all where l.id == own {
            items.append(QSPageItem(id: "space-\(l.id)", title: l.name, subtitle: "\(LayoutMath.count(l.root)) cells", symbol: "rectangle.split.2x1",
                                    section: "This Space", checked: true) { [weak self] in self?.use(l, display: d) })
        }
        for l in ls.all {
            items.append(QSPageItem(id: "layout-\(l.id)", title: l.name, subtitle: "\(LayoutMath.count(l.root)) cells", symbol: "rectangle.split.2x1",
                                    section: "All layouts", checked: l.id == current.id) { [weak self] in self?.use(l, display: d) })
        }
        items.append(QSPageItem(id: "edit-layouts", title: "Edit / create layouts…", symbol: "slider.horizontal.3", section: "Layouts") {
            SettingsWindow.show(tab: .windows)
        })
        return items
    }

    /// The Space on `display` uses `l` from now on, and its windows are arranged into it.
    func use(_ l: SpaceLayout, display d: String) {
        if let s = SpaceManager.shared.current(onDisplay: d) { SpaceManager.shared.update(s.uuid) { $0.layoutID = l.id } }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.arrange(layout: l, display: d) }
        last = ["action": "use", "layout": l.id, "display": d]
    }

    /// New layout = this Space's layout with each cell's app taken from the window filling it; the Space uses it.
    @discardableResult
    func saveFromScreen(display d: String) -> SpaceLayout {
        let base = LayoutStore.shared.layout(forDisplay: d)
        let space = SpaceManager.shared.current(onDisplay: d)
        let name = LayoutStore.shared.uniqueName("\(space.map { SpaceManager.shared.name(for: $0) } ?? "Space") layout")
        let l = SpaceLayout(name: name, root: LayoutEditor.fillFromScreen(LayoutMath.reID(base.root), display: d))
        LayoutStore.shared.save(l)
        if let space { SpaceManager.shared.update(space.uuid) { $0.layoutID = l.id } }
        last = ["action": "save", "layout": l.id, "name": l.name]
        return l
    }

    // MARK: CLI

    func registerCommands() {
        let ipc = IPCServer.shared
        func disp(_ a: [String], _ i: Int) -> String {
            if a.count > i, let s = SpaceManager.shared.resolveDisplay(a[i]) { return s }
            return activeDisplay()
        }
        ipc.register("arrange now", help: "arrange now [display] [layout] — Smart arrange (again = next arrangement)") { a in
            let l = a.count > 1 ? LayoutStore.shared.layout(a[1]) : nil
            return self.arrange(layout: l, display: disp(a, 0))
        }
        ipc.register("arrange current", help: "Smart-place the focused window") { _ in self.arrangeCurrent() }
        ipc.register("arrange last", help: "last arrange result") { _ in self.last }
        ipc.register("arrange learned", help: "learned app → cell counts") { _ in self.learned.value }
        ipc.register("arrange learn", help: "arrange learn <bundle> <layout> <cell-id> [count]") { a in
            let n = a.count > 3 ? Int(a[3]) ?? 1 : 1
            self.learned.value[try arg(a, 0, "bundle"), default: [:]][SmartArrange.key(try arg(a, 1, "layout"), try arg(a, 2, "cell"))] = n
            return self.learned.value
        }
        ipc.register("arrange forget", help: "arrange forget [bundle] — clear learned placements") { a in
            if let b = a.first { self.learned.value[b] = nil } else { self.learned.value = [:] }
            self.lastKey = nil
            return true
        }
        ipc.register("arrange save-from-screen", help: "arrange save-from-screen [display] — Quick Switcher “Save as layout”") { a in
            let l = self.saveFromScreen(display: disp(a, 0)); return ["id": l.id, "name": l.name]
        }
        ipc.register("arrange use", help: "arrange use <layout> [display] — this Space uses it + arrange") { a in
            guard let l = LayoutStore.shared.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            self.use(l, display: disp(a, 1)); return true
        }
    }
}

// MARK: - Swap buttons

/// Round buttons on the shared edges between arranged windows; click swaps the two. Hit-tested in
/// the event tap (the panels never take the mouse, so they don't steal focus); fade after a few seconds or on a
/// click elsewhere.
final class SwapButtons {
    static let shared = SwapButtons()
    struct Button { let a: String; let b: String; let rect: CGRect; let axis: SpacesCore.Axis }   // cells; rect in CG coords
    private(set) var buttons: [Button] = []
    private var panels: [NSPanel] = []
    private var cells: [String: PlacedCell] = [:]
    private var owners: [String: CGWindowID] = [:]
    private var layoutID = ""
    private var pressed: Int?
    private var fade: DispatchWorkItem?
    static let size: CGFloat = 30
    static let visibleSeconds = 6.0
    var last: [String: Any] = [:]

    var isShowing: Bool { !buttons.isEmpty }

    func start() {
        EventTap.shared.add("swap-buttons") { [weak self] t, e in self?.handle(t, e) ?? false }
        NotificationCenter.default.addObserver(forName: .currentSpaceChanged, object: nil, queue: .main) { [weak self] _ in self?.hide("space-changed") }
        IPCServer.shared.register("swap state", help: "swap buttons on screen") { [weak self] _ in self?.state() ?? [:] }
        IPCServer.shared.register("swap hide", help: "hide swap buttons") { [weak self] _ in self?.hide("cli"); return true }
    }

    func show(cells list: [PlacedCell], owners o: [String: CGWindowID], layout: String) {
        hide("replaced")
        cells = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }); owners = o; layoutID = layout
        let gap = GridGeometry.gap, s = Self.size
        for (i, x) in list.enumerated() {
            for y in list[(i + 1)...] where o[x.id] != nil && o[y.id] != nil {
                let (l, r) = x.rect.minX <= y.rect.minX ? (x, y) : (y, x)
                let (t, b) = x.rect.minY <= y.rect.minY ? (x, y) : (y, x)
                let ov = min(l.rect.maxY, r.rect.maxY) - max(l.rect.minY, r.rect.minY)
                if abs(r.rect.minX - l.rect.maxX - gap) <= 2, ov > 2 * s {       // side by side
                    let mid = CGPoint(x: (l.rect.maxX + r.rect.minX) / 2, y: (max(l.rect.minY, r.rect.minY) + min(l.rect.maxY, r.rect.maxY)) / 2)
                    buttons.append(Button(a: l.id, b: r.id, rect: CGRect(x: mid.x - s / 2, y: mid.y - s / 2, width: s, height: s), axis: .columns))
                }
                let oh = min(t.rect.maxX, b.rect.maxX) - max(t.rect.minX, b.rect.minX)
                if abs(b.rect.minY - t.rect.maxY - gap) <= 2, oh > 2 * s {      // stacked
                    let mid = CGPoint(x: (max(t.rect.minX, b.rect.minX) + min(t.rect.maxX, b.rect.maxX)) / 2, y: (t.rect.maxY + b.rect.minY) / 2)
                    buttons.append(Button(a: t.id, b: b.id, rect: CGRect(x: mid.x - s / 2, y: mid.y - s / 2, width: s, height: s), axis: .rows))
                }
            }
        }
        for btn in buttons {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.title = "Spaces Swap"
            p.contentView = NSHostingView(rootView: SwapButtonView(axis: btn.axis))
            let c = CGGeo.toCocoa(CGPoint(x: btn.rect.minX, y: btn.rect.maxY))
            p.setFrame(NSRect(x: c.x, y: c.y, width: s, height: s), display: true)
            p.alphaValue = 1
            p.orderFrontRegardless()
            panels.append(p)
        }
        scheduleFade()
        last = ["action": "show", "count": buttons.count]
    }

    private func scheduleFade() {
        fade?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide("timeout") }
        fade = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleSeconds, execute: w)
    }

    func hide(_ why: String) {
        fade?.cancel(); fade = nil
        guard isShowing || !panels.isEmpty else { return }
        let ps = panels
        panels = []; buttons = []; pressed = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = why == "timeout" ? 0.35 : 0.12
            ps.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { ps.forEach { $0.orderOut(nil) } })
        last = ["action": "hide", "reason": why]
    }

    func swap(_ i: Int) {
        guard let btn = buttons[safe: i], let wa = owners[btn.a], let wb = owners[btn.b], let ca = cells[btn.a], let cb = cells[btn.b] else { return }
        ScreenWindows.place(wa, in: cb.rect)
        ScreenWindows.place(wb, in: ca.rect)
        owners[btn.a] = wb; owners[btn.b] = wa
        SmartArranger.shared.learn(wa, cell: btn.b, layout: layoutID)
        SmartArranger.shared.learn(wb, cell: btn.a, layout: layoutID)
        scheduleFade()
        last = ["action": "swap", "button": i, "a": Int(wa), "b": Int(wb)]
        Log.info("swap: \(wa) ↔ \(wb)")
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        guard isShowing else { return false }
        let p = e.location
        switch type {
        case .leftMouseDown:
            if let i = buttons.firstIndex(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(p) }) { pressed = i; return true }
            DispatchQueue.main.async { self.hide("click-elsewhere") }
            return false
        case .leftMouseUp:
            guard let i = pressed else { return false }
            pressed = nil
            if buttons[safe: i]?.rect.insetBy(dx: -4, dy: -4).contains(p) == true { DispatchQueue.main.async { self.swap(i) } }
            return true
        case .leftMouseDragged:
            return pressed != nil
        default: return false
        }
    }

    func state() -> [String: Any] {
        ["showing": isShowing, "last": last,
         "buttons": buttons.map { b in
             ["a": cells[b.a]?.number ?? 0, "b": cells[b.b]?.number ?? 0, "axis": b.axis.rawValue,
              "wa": Int(owners[b.a] ?? 0), "wb": Int(owners[b.b] ?? 0), "rect": WindowEngine.shared.rectDict(b.rect)] as [String: Any]
         }]
    }
}

struct SwapButtonView: View {
    let axis: SpacesCore.Axis
    var body: some View {
        ZStack {
            Circle().fill(Color.purple)
            Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
            Image(systemName: axis == .columns ? "arrow.left.arrow.right" : "arrow.up.arrow.down")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: SwapButtons.size, height: SwapButtons.size)
    }
}

// MARK: - Space page: layout picker

struct SpaceLayoutSection: View {
    let uuid: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.tick
        let sm = SpaceManager.shared
        let rec = sm.record(uuid)
        VStack(alignment: .leading, spacing: 8) {
            Text("Layout")
            HStack {
                Picker("", selection: Binding(get: { rec?.layoutID ?? "" },
                                              set: { v in sm.update(uuid) { $0.layoutID = v.isEmpty ? nil : v }
                                                  NotificationCenter.default.post(name: .modelChanged, object: nil) })) {
                    Text("Default (Two columns)").tag("")
                    ForEach(LayoutStore.shared.all, id: \.id) { l in Text(l.name).tag(l.id) }
                }
                .labelsHidden().frame(maxWidth: 200)
                Spacer(minLength: 0)
            }
            HStack {
                if let s = sm.space(uuid: uuid), s.isCurrent {
                    Button("Arrange now") { SmartArranger.shared.arrange(display: s.displayUUID) }.fixedSize()
                }
                Button("Edit layouts…") { SettingsWindow.show(tab: .windows) }.fixedSize()
            }
            Toggle("Arrange when I enter this Space", isOn: Binding(get: { rec?.arrangeOnEnter ?? false },
                                                                     set: { v in sm.update(uuid) { $0.arrangeOnEnter = v } }))
        }
    }
}
