import AppKit
import SwiftUI
import SpacesCore

/// Settings → Windows → Layouts: list, editor (grid, app per cell, "Use what's on screen",
/// Spaces that use it), Save. Edits happen on a draft; Save writes it to layouts.json.
enum LayoutEditor {
    static let selection = Box<String>("two-columns")
    static func install() {
        WindowsSettings.sections.append((order: 2, view: { AnyView(LayoutEditorView()) }))
        IPCServer.shared.register("layout fill-from-screen", help: "layout fill-from-screen <layout> [display] — assign each cell the app of the window filling it") { a in
            guard var l = LayoutStore.shared.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            let d = a.count > 1 ? SpaceManager.shared.resolveDisplay(a[1]) : SpaceManager.shared.activeDisplayUUID
            l.root = fillFromScreen(l.root, display: d ?? SpaceManager.shared.activeDisplayUUID)
            LayoutStore.shared.save(l)
            return LayoutMath.cells(l.root, in: .init(x: 0, y: 0, width: 100, height: 100)).map { $0.app ?? "" }
        }
        IPCServer.shared.register("layout editor", help: "layout editor <layout> — open Settings → Windows on that layout") { a in
            guard let l = LayoutStore.shared.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            selection.v = l.id
            return true
        }
    }

    /// "Use what's on screen": each cell gets the app of the window that fills it (or overlaps it most) on `display`.
    static func fillFromScreen(_ root: LayoutNode, display: String) -> LayoutNode {
        guard let scr = SpaceManager.shared.screen(forDisplay: display) else { return root }
        let wins = ScreenWindows.list(display: display)
        var out = root
        var used = Set<CGWindowID>()
        for c in LayoutMath.cells(root, in: GridGeometry.area(scr), gap: GridGeometry.gap) {
            let best = wins.filter { !used.contains($0.wid) && $0.frame.intersection(c.rect).area > 0.25 * c.rect.area }
                .max { $0.frame.intersection(c.rect).area < $1.frame.intersection(c.rect).area }
            if let b = best { used.insert(b.wid) }
            LayoutMath.setApp(&out, cell: c.id, app: best?.bundleID)
        }
        return out
    }

    static func appName(_ bundle: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
    }
}

struct LayoutEditorView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var sel = LayoutEditor.selection
    @StateObject private var draft = Box<SpaceLayout?>(nil)

    var store: LayoutStore { .shared }
    var current: SpaceLayout? { store.layout(sel.v) ?? store.all.first }
    var working: SpaceLayout? { draft.v?.id == current?.id ? draft.v : current }
    var dirty: Bool { draft.v != nil && draft.v != current }

    func edit(_ f: (inout SpaceLayout) -> Void) {
        guard var l = working else { return }
        f(&l); draft.v = l
    }

    var body: some View {
        let _ = model.tick
        Section("Layouts") {
            HStack(alignment: .top, spacing: 14) {
                list
                if let l = working { editor(l) } else { Text("No layouts").foregroundStyle(.secondary) }
            }
        }
    }

    var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.all) { l in
                HStack {
                    Text(l.name).lineLimit(1)
                    Spacer()
                    if !store.spaces(using: l.id).isEmpty { Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary).font(.caption) }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(l.id == current?.id ? Color.accentColor.opacity(0.3) : .clear))
                .contentShape(Rectangle())
                .onTapGesture { sel.v = l.id; draft.v = nil }
            }
            HStack(spacing: 6) {
                Button { let l = SpaceLayout(name: store.uniqueName("New layout"), root: LayoutMath.reID(SpaceLayout.builtIns[0].root)); store.save(l); sel.v = l.id; draft.v = nil } label: { Image(systemName: "plus") }
                    .help("New layout")
                Button { if let c = current { let l = SpaceLayout(name: store.uniqueName(c.name + " copy"), root: c.root); store.save(l); sel.v = l.id; draft.v = nil } } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplicate")
                Button { if let c = current { store.delete(c.id); sel.v = store.all.first?.id ?? ""; draft.v = nil } } label: { Image(systemName: "minus") }
                    .help("Delete layout").disabled(store.all.count <= 1)
            }
            .padding(.top, 6)
        }
        .frame(width: 170, alignment: .leading)
    }

    func editor(_ l: SpaceLayout) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: Binding(get: { working?.name ?? "" }, set: { v in edit { $0.name = v } }))
            LayoutCanvas(layout: l, onSplit: { id, other in
                edit { w in
                    let r = LayoutMath.cells(w.root, in: LayoutCanvas.box).first { $0.id == id }?.rect ?? .zero
                    let ax = LayoutMath.naturalAxis(for: r); LayoutMath.split(&w.root, cell: id, axis: other ? ax.other : ax)
                }
            }, onRemove: { id in edit { LayoutMath.remove(&$0.root, cell: id) } },
               onDivider: { d, f in edit { LayoutMath.setDivider(&$0.root, path: d.path, index: d.index, fraction: f) } })
            Text("Click a cell to split it (⇧-click: the other way) · drag a divider · × removes a cell").font(.caption).foregroundStyle(.secondary)

            ForEach(LayoutMath.cells(l.root, in: LayoutCanvas.box), id: \.id) { c in
                Picker("Cell \(c.number) app", selection: Binding(get: { c.app ?? "" }, set: { v in edit { LayoutMath.setApp(&$0.root, cell: c.id, app: v.isEmpty ? nil : v) } })) {
                    Text("Any window").tag("")
                    ForEach(appChoices(including: c.app), id: \.self) { b in Text(LayoutEditor.appName(b)).tag(b) }
                }
            }
            Button("Use what's on screen") { edit { $0.root = LayoutEditor.fillFromScreen($0.root, display: SpaceManager.shared.activeDisplayUUID) } }
                .help("Assign each cell the app whose window fills it on the active display right now")

            Text("Spaces that use it").font(.subheadline.weight(.semibold)).padding(.top, 4)
            let using = Set(store.spaces(using: l.id))
            ForEach(SpaceManager.shared.allSpaces.filter { !$0.isFullscreen }, id: \.uuid) { s in
                Toggle(SpaceManager.shared.name(for: s), isOn: Binding(get: { using.contains(s.uuid) }, set: { on in
                    var u = using; if on { u.insert(s.uuid) } else { u.remove(s.uuid) }
                    store.setSpaces(u, for: l.id)
                }))
            }

            HStack {
                if l.builtIn { Text("Built-in — edits are kept until you reset it").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if l.builtIn, let orig = SpaceLayout.builtIns.first(where: { $0.id == l.id }) {
                    Button("Reset") { store.save(orig); draft.v = nil }
                }
                Button("Revert") { draft.v = nil }.disabled(!dirty)
                Button("Save") { if let d = draft.v { store.save(d) }; draft.v = nil }.keyboardShortcut("s").disabled(!dirty)
            }
        }
    }

    func appChoices(including cur: String?) -> [String] {
        var ids = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        if let cur, !ids.contains(cur) { ids.append(cur) }
        return Array(Set(ids)).filter { $0 != Bundle.main.bundleIdentifier }.sorted { LayoutEditor.appName($0).lowercased() < LayoutEditor.appName($1).lowercased() }
    }
}

/// Small interactive grid preview used by the layout editor.
struct LayoutCanvas: View {
    static let box = CGRect(x: 0, y: 0, width: 360, height: 220)
    let layout: SpaceLayout
    let onSplit: (String, Bool) -> Void
    let onRemove: (String) -> Void
    let onDivider: (LayoutDivider, Double) -> Void
    let gap: CGFloat = 4

    var body: some View {
        let cells = LayoutMath.cells(layout.root, in: Self.box, gap: gap)
        let divs = LayoutMath.dividers(layout.root, in: Self.box, gap: gap, hit: 10)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06))
            ForEach(cells, id: \.id) { c in
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5))
                    VStack(spacing: 2) {
                        Text("\(c.number)").font(.system(size: 16, weight: .bold, design: .rounded))
                        if let a = c.app { Text(LayoutEditor.appName(a)).font(.system(size: 10)).lineLimit(1) }
                    }
                }
                .frame(width: c.rect.width, height: c.rect.height)
                .contentShape(Rectangle())
                .onTapGesture { onSplit(c.id, NSEvent.modifierFlags.contains(.shift)) }
                .offset(x: c.rect.minX, y: c.rect.minY)
                if cells.count > 1 {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                        .onTapGesture { onRemove(c.id) }
                        .offset(x: c.rect.maxX - 17, y: c.rect.minY + 3)
                }
            }
            ForEach(Array(divs.enumerated()), id: \.offset) { _, d in
                Rectangle().fill(Color.accentColor.opacity(0.001))
                    .frame(width: d.rect.width, height: d.rect.height)
                    .overlay(Capsule().fill(Color.accentColor).frame(width: d.axis == .columns ? 4 : 28, height: d.axis == .columns ? 28 : 4))
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { g in
                        let f = d.axis == .columns ? (g.location.x - d.span.minX) / d.span.width : (g.location.y - d.span.minY) / d.span.height
                        onDivider(d, Double(f))
                    })
                    .offset(x: d.rect.minX, y: d.rect.minY)
            }
        }
        .coordinateSpace(name: "canvas")
        .frame(width: Self.box.width, height: Self.box.height, alignment: .topLeading)
    }
}
