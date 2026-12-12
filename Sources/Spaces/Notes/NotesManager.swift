import AppKit
import SwiftUI
import SpacesCore

/// Per-Space notes & checklists. A note's panel is created only while its Space is current on
/// some display, so macOS puts the window on that Space and it stays there (no private API needed). Moving a note
/// to another Space/display = close its panel, re-home it, and let `ensure()` create it where it belongs.
final class NotesManager: NSObject, NSWindowDelegate {
    static let shared = NotesManager()
    let store = Persisted<[Note]>("notes.json", default: [])
    private(set) var panels: [String: NotePanel] = [:]
    private var models: [String: NoteModel] = [:]
    var last: [String: Any] = [:]

    var notes: [Note] { store.value }
    func note(_ id: String) -> Note? { store.value.first { $0.id == id } }
    var hidden: Bool { Settings.current.notesHidden }

    func start() {
        Shortcuts.bind(.openNotes) { [weak self] in self?.openForCurrent() }
        QuickSwitcher.onNewChecklist = { [weak self] uuid in self?.create(.checklist, space: uuid, focus: true) }
        QuickSwitcher.onToggleNotes = { [weak self] in self?.toggleAll() }
        for n in [Notification.Name.currentSpaceChanged, .spacesChanged] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.ensure() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.ensure() }
        }
        StatusMenu.actionSections.append { [weak self] m in self?.menuSection(m) }
        SpacePageSections.sections.append((order: 30, view: { AnyView(SpaceNotesSection(uuid: $0)) }))
        registerCommands()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.ensure() }
    }

    // MARK: model

    func update(_ id: String, _ f: (inout Note) -> Void) {
        guard let i = store.value.firstIndex(where: { $0.id == id }) else { return }
        var n = store.value[i]; f(&n)
        guard n != store.value[i] else { return }
        store.value[i] = n
        if let m = models[id], m.note != n { m.note = n }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
    }

    /// Edits coming from the SwiftUI editor.
    fileprivate func modelChanged(_ n: Note) {
        guard let i = store.value.firstIndex(where: { $0.id == n.id }), store.value[i] != n else { return }
        store.value[i] = n
    }

    // MARK: panels

    /// Create panels for open notes whose Space is current on some display; drop panels that shouldn't exist.
    func ensure() {
        let sm = SpaceManager.shared
        for (id, p) in panels {
            guard let n = note(id), !hidden, !n.closed, sm.space(uuid: n.spaceUUID) != nil else { closePanel(id); continue }
            _ = p
        }
        guard !hidden else { return }
        for n in store.value where panels[n.id] == nil && !n.closed {
            guard let s = sm.space(uuid: n.spaceUUID), s.isCurrent, !s.isFullscreen,
                  let scr = sm.screen(forDisplay: s.displayUUID) else { continue }
            makePanel(n, on: scr)
        }
    }

    private func makePanel(_ n: Note, on scr: NSScreen) {
        let vf = scr.visibleFrame
        let siblings = store.value.filter { $0.spaceUUID == n.spaceUUID && $0.id != n.id && $0.frame != nil }.count
        var f = n.frame.flatMap { scr.frame.intersects($0) ? NoteGeometry.clamp($0, in: vf) : nil } ?? NoteGeometry.newFrame(index: siblings, in: vf)
        if let e = n.dockEdge { f = NoteGeometry.dock(f, in: vf).frame; _ = e }
        let m = NoteModel(note: n)
        let p = NotePanel(contentRect: f, styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel, .utilityWindow],
                          backing: .buffered, defer: false)
        p.noteID = n.id
        p.title = "Spaces Note \(n.id)"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach { p.standardWindowButton($0)?.isHidden = true }
        p.level = .floating
        p.collectionBehavior = [.fullScreenNone, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = false
        p.minSize = NoteGeometry.minSize
        p.hasShadow = !n.docked
        p.contentView = NSHostingView(rootView: NoteView(m: m))
        p.setFrame(f, display: false)
        p.delegate = self
        panels[n.id] = p; models[n.id] = m
        p.orderFrontRegardless()
        if n.frame != f { update(n.id) { $0.frame = f } }
        Log.info("notes: panel \(n.id) on Space \(n.spaceUUID.prefix(8))")
    }

    private func closePanel(_ id: String) {
        guard let p = panels.removeValue(forKey: id) else { return }
        models[id] = nil
        p.delegate = nil
        p.orderOut(nil); p.close()
    }

    func windowDidMove(_ n: Notification) { saveFrame(n) }
    func windowDidResize(_ n: Notification) { saveFrame(n) }
    private func saveFrame(_ n: Notification) {
        guard let p = n.object as? NotePanel, panels[p.noteID] === p else { return }
        update(p.noteID) { $0.frame = p.frame }
    }

    func focus(_ id: String) {
        guard let p = panels[id] else { return }
        p.makeKeyAndOrderFront(nil)
        models[id]?.wantsFocus = true
        models[id]?.focusTick &+= 1
    }

    // MARK: actions

    /// The current Space on the display under the pointer.
    func currentSpace(display: String? = nil) -> LiveSpace? {
        let d = display ?? NSScreen.underMouse?.displayUUID ?? SpaceManager.shared.activeDisplayUUID
        return SpaceManager.shared.current(onDisplay: d)
    }

    /// ⌃⌥N: show this Space's notes (reopening closed ones) and focus the first; create one if there are none.
    @discardableResult
    func openForCurrent(display: String? = nil) -> String? {
        SpaceManager.shared.refresh()
        guard let s = currentSpace(display: display) else { NSSound.beep(); return nil }
        if hidden { setHidden(false) }
        let mine = store.value.filter { $0.spaceUUID == s.uuid }
        guard !mine.isEmpty else {
            let id = create(.text, space: s.uuid, focus: true); last = ["action": "open", "created": id, "space": s.uuid]; return id
        }
        for n in mine where n.closed { update(n.id) { $0.closed = false } }
        ensure()
        let first = mine.sorted { $0.created < $1.created }.first!.id
        mine.forEach { panels[$0.id]?.orderFrontRegardless() }
        focus(first)
        last = ["action": "open", "focused": first, "space": s.uuid, "count": mine.count]
        return first
    }

    @discardableResult
    func create(_ kind: Note.Kind, space uuid: String, text: String = "", focus: Bool = false) -> String {
        var n = Note(spaceUUID: uuid, kind: kind, text: kind == .text ? text : "")
        if kind == .checklist && !text.isEmpty { n.items = [Note.Item(text: text)] }
        store.value.append(n)
        if hidden && focus { setHidden(false) }
        ensure()
        if focus { DispatchQueue.main.async { self.focus(n.id) } }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
        last = ["action": "create", "id": n.id, "kind": kind.rawValue, "space": uuid]
        Log.info("notes: new \(kind.rawValue) \(n.id) on \(uuid.prefix(8))")
        return n.id
    }

    func close(_ id: String) {
        update(id) { $0.closed = true }; closePanel(id)
        last = ["action": "close", "id": id]
    }

    func delete(_ id: String) {
        closePanel(id); store.value.removeAll { $0.id == id }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
        last = ["action": "delete", "id": id]
    }

    /// ⌘⇧W: dock to the nearer side edge (compact, no shadow) / undock back to where it was.
    func toggleDock(_ id: String) {
        guard let n = note(id), let p = panels[id], let scr = p.screen ?? SpaceManager.shared.screen(forDisplay: SpaceManager.shared.space(uuid: n.spaceUUID)?.displayUUID ?? "") else { return }
        let vf = scr.visibleFrame
        if n.docked {
            let f = NoteGeometry.clamp(n.undockedFrame ?? NoteGeometry.newFrame(index: 0, in: vf), in: vf)
            update(id) { $0.dockEdge = nil; $0.undockedFrame = nil }
            p.hasShadow = true
            p.setFrame(f, display: true, animate: true)
        } else {
            let (f, e) = NoteGeometry.dock(p.frame, in: vf)
            update(id) { $0.undockedFrame = p.frame; $0.dockEdge = e }
            p.hasShadow = false
            p.setFrame(f, display: true, animate: true)
        }
        update(id) { $0.frame = p.frame }
        last = ["action": "dock", "id": id, "docked": note(id)?.docked ?? false]
    }

    func moveToSpace(_ id: String, space uuid: String) {
        let sm = SpaceManager.shared
        guard let n = note(id), let to = sm.space(uuid: uuid) else { return }
        let fromD = sm.space(uuid: n.spaceUUID)?.displayUUID
        var f = n.frame
        if fromD != to.displayUUID, let a = fromD.flatMap({ sm.screen(forDisplay: $0) }), let b = sm.screen(forDisplay: to.displayUUID), let fr = f {
            f = NoteGeometry.move(fr, from: a.visibleFrame, to: b.visibleFrame)
        }
        closePanel(id)
        update(id) { $0.spaceUUID = uuid; $0.frame = f; if $0.undockedFrame != nil, let f { $0.undockedFrame = f } }
        ensure()
        last = ["action": "move", "id": id, "space": uuid]
        Log.info("notes: \(id) → Space \(uuid.prefix(8))")
    }

    /// Move to another monitor = onto the Space currently shown there.
    func moveToDisplay(_ id: String, display: String) {
        guard let s = SpaceManager.shared.current(onDisplay: display) else { return }
        moveToSpace(id, space: s.uuid)
    }

    func setHidden(_ h: Bool) {
        var st = Settings.current; st.notesHidden = h; Settings.current = st
        ensure()
        last = ["action": h ? "hide-all" : "show-all"]
    }
    func toggleAll() { setHidden(!hidden) }

    // MARK: menu bar

    private func menuSection(_ m: NSMenu) {
        let sb = StatusBarController.shared
        if m.items.last?.isSeparatorItem == false { m.addItem(.separator()) }
        let open = ClosureMenuItem(title: "Notes for This Space") { [weak self] in self?.openForCurrent() }
        if let h = Shortcuts.hotkey(.openNotes) { open.toolTip = h.display }
        m.addItem(open)
        sb.addItem(m, "New Checklist", mods: []) { [weak self] in
            if let s = self?.currentSpace() { self?.create(.checklist, space: s.uuid, focus: true) }
        }
        sb.addItem(m, hidden ? "Show All Notes" : "Hide All Notes", mods: []) { [weak self] in self?.toggleAll() }
    }

    // MARK: CLI

    func panelInfo(_ id: String) -> [String: Any] {
        guard let p = panels[id] else { return [:] }
        return ["visible": p.isVisible, "onActiveSpace": p.isOnActiveSpace, "key": p.isKeyWindow, "windowNumber": p.windowNumber,
                "frame": ["x": p.frame.minX, "y": p.frame.minY, "w": p.frame.width, "h": p.frame.height], "shadow": p.hasShadow,
                "titlebar": p.frame.height - p.contentLayoutRect.height]
    }

    func dict(_ n: Note) -> [String: Any] {
        ["id": n.id, "space": n.spaceUUID, "kind": n.kind.rawValue, "title": n.title, "text": n.text,
         "items": n.items.map { ["text": $0.text, "done": $0.done] }, "docked": n.docked, "edge": n.dockEdge?.rawValue ?? "",
         "closed": n.closed, "frame": n.frame.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] } ?? [:],
         "panel": panelInfo(n.id)]
    }

    func registerCommands() {
        let ipc = IPCServer.shared
        func need(_ a: [String]) throws -> Note {
            guard let n = note(try arg(a, 0, "note")) else { throw IPCServer.CommandError("no such note") }
            return n
        }
        ipc.register("notes list", help: "notes list [space] — all notes (or one Space's)") { a in
            let sp = a.first.flatMap { SpaceManager.shared.resolve($0)?.uuid }
            return self.store.value.filter { sp == nil || $0.spaceUUID == sp }.map(self.dict)
        }
        ipc.register("notes show", help: "notes show <id>") { a in self.dict(try need(a)) }
        ipc.register("notes state", help: "hidden flag, open panels, key note") { _ in
            ["hidden": self.hidden, "panels": self.panels.keys.sorted(), "key": self.panels.first { $0.value.isKeyWindow }?.key ?? "",
             "count": self.store.value.count, "last": self.last] as [String: Any]
        }
        ipc.register("notes new", help: "notes new <text|checklist> [space|current] [content…] — returns id") { a in
            guard let k = Note.Kind(rawValue: try arg(a, 0, "kind")) else { throw IPCServer.CommandError("kind: text|checklist") }
            let s = a.count > 1 && a[1] != "current" ? SpaceManager.shared.resolve(a[1]) : self.currentSpace()
            guard let s else { throw IPCServer.CommandError("no such space") }
            return self.create(k, space: s.uuid, text: a.dropFirst(2).joined(separator: " "))
        }
        ipc.register("notes open", help: "notes open [display] — ⌃⌥N") { a in
            self.openForCurrent(display: a.first.flatMap { SpaceManager.shared.resolveDisplay($0) }) ?? ""
        }
        ipc.register("notes set-text", help: "notes set-text <id> <text…>") { a in
            let n = try need(a); self.update(n.id) { $0.text = a.dropFirst().joined(separator: " ") }; return self.dict(self.note(n.id)!)
        }
        ipc.register("notes add-item", help: "notes add-item <id> <text…>") { a in
            let n = try need(a); self.update(n.id) { $0.items.append(.init(text: a.dropFirst().joined(separator: " "))) }; return self.dict(self.note(n.id)!)
        }
        ipc.register("notes check", help: "notes check <id> <item#> [true|false]") { a in
            let n = try need(a); let i = (Int(try arg(a, 1, "item")) ?? 0) - 1
            guard n.items.indices.contains(i) else { throw IPCServer.CommandError("no such item") }
            self.update(n.id) { $0.items[i].done = a.count > 2 ? a[2] == "true" : !$0.items[i].done }
            return self.dict(self.note(n.id)!)
        }
        ipc.register("notes convert", help: "notes convert <id> <text|checklist>") { a in
            let n = try need(a); guard let k = Note.Kind(rawValue: try arg(a, 1, "kind")) else { throw IPCServer.CommandError("kind") }
            self.update(n.id) { $0.convert(to: k) }; return self.dict(self.note(n.id)!)
        }
        ipc.register("notes dock", help: "notes dock <id> — toggle dock") { a in self.toggleDock(try need(a).id); return self.dict(self.note(try arg(a, 0, "note"))!) }
        ipc.register("notes move", help: "notes move <id> <space>") { a in
            let n = try need(a); guard let s = SpaceManager.shared.resolve(try arg(a, 1, "space")) else { throw IPCServer.CommandError("no such space") }
            self.moveToSpace(n.id, space: s.uuid); return self.dict(self.note(n.id)!)
        }
        ipc.register("notes move-display", help: "notes move-display <id> <display>") { a in
            let n = try need(a); guard let d = SpaceManager.shared.resolveDisplay(try arg(a, 1, "display")) else { throw IPCServer.CommandError("no such display") }
            self.moveToDisplay(n.id, display: d); return self.dict(self.note(n.id)!)
        }
        ipc.register("notes frame", help: "notes frame <id> <x> <y> <w> <h> (Cocoa coords)") { a in
            let n = try need(a); let v = a.dropFirst().compactMap { Double($0) }
            guard v.count == 4, let p = self.panels[n.id] else { throw IPCServer.CommandError("need x y w h and an open panel") }
            p.setFrame(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), display: true); return self.dict(self.note(n.id)!)
        }
        ipc.register("notes focus", help: "notes focus <id>") { a in self.focus(try need(a).id); return true }
        ipc.register("notes close", help: "notes close <id> (× — reopen with ⌃⌥N)") { a in self.close(try need(a).id); return true }
        ipc.register("notes delete", help: "notes delete <id>") { a in self.delete(try need(a).id); return true }
        ipc.register("notes toggle-all", help: "⌘H: hide/show all notes") { _ in self.toggleAll(); return self.hidden }
    }
}

// MARK: - Panel

final class NotePanel: NSPanel {
    var noteID = ""
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if let h = Shortcuts.hotkey(.dockNote), e.keyCode == h.keyCode, Hotkey.Mods(e.modifierFlags) == h.mods {
            NotesManager.shared.toggleDock(noteID); return true
        }
        return super.performKeyEquivalent(with: e)
    }
}

extension Hotkey.Mods {
    init(_ f: NSEvent.ModifierFlags) {
        var m: Hotkey.Mods = []
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.command) { m.insert(.command) }
        self = m
    }
}

// MARK: - SwiftUI

final class NoteModel: ObservableObject {
    @Published var note: Note { didSet { if note != oldValue { NotesManager.shared.modelChanged(note) } } }
    @Published var focusTick = 0
    /// Only notes the user opened take keyboard focus (a note appearing on a Space switch must not).
    var wantsFocus = false
    init(note: Note) { self.note = note }
}

struct NoteView: View {
    @ObservedObject var m: NoteModel
    @FocusState private var focus: String?     // "text" or item id

    var body: some View {
        let n = m.note
        let rec = SpaceManager.shared.record(n.spaceUUID)
        let tint = Color(nsColor: SpaceVisuals.color(rec))
        VStack(spacing: 0) {
            header(n, tint: tint)
            Group {
                if n.kind == .text {
                    TextEditor(text: $m.note.text)
                        .font(.system(size: n.docked ? 12 : 13))
                        .scrollContentBackground(.hidden)
                        .focused($focus, equals: "text")
                        .padding(.horizontal, n.docked ? 4 : 8).padding(.bottom, 6)
                } else {
                    checklist(n)
                }
            }
        }
        .background(tint.opacity(0.10))
        .onAppear { if m.wantsFocus { requestFocus() } }
        .onChange(of: m.focusTick) { _, _ in requestFocus() }
    }

    private func requestFocus() {
        m.wantsFocus = false
        DispatchQueue.main.async {
            if m.note.kind == .text { focus = "text" }
            else { focus = m.note.items.last(where: { $0.text.isEmpty })?.id ?? m.note.items.last?.id }
        }
    }

    func header(_ n: Note, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8).allowsHitTesting(false)
            if n.docked { Image(systemName: n.dockEdge == .left ? "sidebar.left" : "sidebar.right").font(.system(size: 10)).foregroundStyle(.secondary) }
            Text(n.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).allowsHitTesting(false)
            Spacer(minLength: 4)
            if n.kind == .checklist {
                let p = n.progress
                Text("\(p.done)/\(p.total)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            menu(n)
            Button { NotesManager.shared.close(n.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Close (⌃⌥N reopens)")
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 28)
        .background(ZStack { tint.opacity(0.22); DragHandle() })      // drag the note by its header
    }

    func menu(_ n: Note) -> some View {
        let sm = SpaceManager.shared
        let nm = NotesManager.shared
        return Menu {
            Button("New Note") { nm.create(.text, space: n.spaceUUID, focus: true) }
            Button("New Checklist") { nm.create(.checklist, space: n.spaceUUID, focus: true) }
            Divider()
            Button(n.kind == .text ? "Convert to Checklist" : "Convert to Text") { nm.update(n.id) { $0.convert(to: n.kind == .text ? .checklist : .text) } }
            if n.kind == .checklist { Button("Clear Completed") { nm.update(n.id) { $0.items.removeAll { $0.done }; if $0.items.isEmpty { $0.items = [.init(text: "")] } } } }
            Button(n.docked ? "Undock  ⌘⇧W" : "Dock to Edge  ⌘⇧W") { nm.toggleDock(n.id) }
            Menu("Move to Space") {
                ForEach(sm.allSpaces.filter { !$0.isFullscreen }, id: \.uuid) { s in
                    Button((s.uuid == n.spaceUUID ? "✓ " : "") + "\(s.globalIndex). " + sm.name(for: s)) { nm.moveToSpace(n.id, space: s.uuid) }
                        .disabled(s.uuid == n.spaceUUID)
                }
            }
            if sm.displays.count > 1 {
                Menu("Move to Display") {
                    ForEach(sm.displays, id: \.uuid) { d in
                        Button(sm.screen(forDisplay: d.uuid)?.displayName ?? d.uuid) { nm.moveToDisplay(n.id, display: d.uuid) }
                            .disabled(sm.space(uuid: n.spaceUUID)?.displayUUID == d.uuid)
                    }
                }
            }
            Divider()
            Button("Delete Note", role: .destructive) { nm.delete(n.id) }
        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 12)) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
    }

    func checklist(_ n: Note) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach($m.note.items) { $item in
                    HStack(spacing: 6) {
                        Button { item.done.toggle() } label: {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14)).foregroundStyle(item.done ? Color.accentColor : .secondary)
                        }.buttonStyle(.plain)
                        TextField("Item", text: $item.text)
                            .textFieldStyle(.plain).font(.system(size: n.docked ? 12 : 13))
                            .strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                            .focused($focus, equals: item.id)
                            .onSubmit { addAfter(item.id) }
                    }
                    .padding(.vertical, 2)
                    .contextMenu { Button("Delete Item") { m.note.items.removeAll { $0.id == item.id }; if m.note.items.isEmpty { m.note.items = [.init(text: "")] } } }
                }
                Button { addAfter(m.note.items.last?.id ?? "") } label: {
                    Label("Add item", systemImage: "plus").font(.system(size: 11))
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 4)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
    }

    /// Return in an item: new item below (an empty item just keeps focus).
    private func addAfter(_ id: String) {
        guard let i = m.note.items.firstIndex(where: { $0.id == id }) else { m.note.items.append(.init(text: "")); focus = m.note.items.last?.id; return }
        if m.note.items[i].text.isEmpty && i == m.note.items.count - 1 { focus = id; return }
        let it = Note.Item(text: "")
        m.note.items.insert(it, at: i + 1)
        DispatchQueue.main.async { focus = it.id }
    }
}

// MARK: - Space page section

struct SpaceNotesSection: View {
    let uuid: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.tick
        let nm = NotesManager.shared
        let mine = nm.notes.filter { $0.spaceUUID == uuid }
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
            if mine.isEmpty { Text("No notes on this Space.").font(.caption).foregroundStyle(.secondary) }
            ForEach(mine) { n in
                HStack(spacing: 6) {
                    Image(systemName: n.kind == .text ? "note.text" : "checklist").foregroundStyle(.secondary)
                    Text(n.title).lineLimit(1)
                    if n.kind == .checklist { Text("\(n.progress.done)/\(n.progress.total)").font(.caption).foregroundStyle(.secondary) }
                    if n.closed { Text("closed").font(.caption).foregroundStyle(.tertiary) }
                    Spacer()
                }
            }
            HStack {
                Button("New Note") { nm.create(.text, space: uuid) }.fixedSize()
                Button("New Checklist") { nm.create(.checklist, space: uuid) }.fixedSize()
            }
        }
    }
}

/// Header background that drags the window exactly like a title bar (AppKit performDrag).
struct DragHandle: NSViewRepresentable {
    final class V: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}
