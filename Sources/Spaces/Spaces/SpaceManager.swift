import AppKit
import SpacesCore

/// Live Space topology + persisted per-Space records.
final class SpaceManager {
    static let shared = SpaceManager()

    private(set) var displays: [LiveDisplay] = []
    private let store = Persisted<[SpaceRecord]>("spaces.json", default: [])
    private var heartbeat: Timer?
    private(set) var lastChange = Date()

    struct Change { let display: String; let from: LiveSpace?; let to: LiveSpace }
    /// Synchronous listeners for current-Space changes (in addition to the notification).
    var onCurrentChange: [(Change) -> Void] = []

    var records: [SpaceRecord] { store.value }

    func start() {
        refresh(force: true)
        let wc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification] {
            wc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh(force: true)
        }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        heartbeat?.tolerance = 0.2
        registerCommands()
    }

    // MARK: topology

    /// Display UUIDs ordered left→right by screen origin (stable, matches what users see).
    static func displayOrder() -> [String] {
        NSScreen.screens.sorted { ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY) }.compactMap(\.displayUUID)
    }

    func refresh(force: Bool = false) {
        let raw = PrivateAPI.managedDisplaySpaces()
        guard !raw.isEmpty else { return }
        let new = SpaceIdentity.parse(cgs: raw, displayOrder: Self.displayOrder())
        let old = displays
        guard force || new != old else { return }
        displays = new
        lastChange = Date()

        let topologyChanged = new.map { $0.spaces.map(\.uuid) } != old.map { $0.spaces.map(\.uuid) } || new.map(\.uuid) != old.map(\.uuid)
        if topologyChanged || force {
            let r = SpaceIdentity.reconcile(stored: store.value, live: allSpaces)
            if !r.rekeyed.isEmpty {
                Log.info("spaces: re-keyed \(r.rekeyed)")
                NotificationCenter.default.post(name: .spacesRekeyed, object: nil, userInfo: ["map": r.rekeyed])
            }
            if !r.created.isEmpty { Log.info("spaces: new \(r.created)") }
            if r.records != store.value { store.value = r.records }
            NotificationCenter.default.post(name: .spacesChanged, object: nil)
        }
        // current-space changes per display
        for d in new {
            let prevCur = old.first { $0.uuid == d.uuid }?.currentSpaceID
            guard prevCur != d.currentSpaceID, let to = d.spaces.first(where: { $0.id == d.currentSpaceID }) else { continue }
            let from = old.first { $0.uuid == d.uuid }?.spaces.first { $0.id == prevCur }
            let c = Change(display: d.uuid, from: from, to: to)
            if !old.isEmpty { Log.info("space: \(d.uuid.prefix(8)) \(from.map { name(for: $0) } ?? "-") → \(name(for: to))") }
            onCurrentChange.forEach { $0(c) }
            NotificationCenter.default.post(name: .currentSpaceChanged, object: nil, userInfo: ["change": c])
        }
        StatusBarController.shared.refresh()
    }

    var allSpaces: [LiveSpace] { displays.flatMap(\.spaces) }
    /// Regular desktops in global order (what 1–9 / "space N" address).
    var desktops: [LiveSpace] { allSpaces.filter { !$0.isFullscreen } }

    func space(globalIndex n: Int) -> LiveSpace? { desktops.first { $0.globalIndex == n } }
    func space(uuid: String) -> LiveSpace? { allSpaces.first { $0.uuid == uuid } }
    func space(id: Int) -> LiveSpace? { allSpaces.first { $0.id == id } }

    /// Resolve CLI/user reference: global index, uuid, or name (case-insensitive).
    func resolve(_ ref: String) -> LiveSpace? {
        if let n = Int(ref) { return space(globalIndex: n) }
        if let s = space(uuid: ref) { return s }
        return allSpaces.first { name(for: $0).caseInsensitiveCompare(ref) == .orderedSame }
    }

    func current(onDisplay uuid: String) -> LiveSpace? {
        guard let d = displays.first(where: { $0.uuid == uuid }) else { return nil }
        return d.spaces.first { $0.id == d.currentSpaceID }
    }

    /// Display owning the active menu bar (keyboard focus); falls back to the screen under the mouse, then the first.
    var activeDisplayUUID: String {
        if let u = PrivateAPI.activeMenuBarDisplayUUID(), displays.contains(where: { $0.uuid == u }) { return u }
        if let u = NSScreen.underMouse?.displayUUID, displays.contains(where: { $0.uuid == u }) { return u }
        // "Main" display in CGS is sometimes reported as the literal "Main"
        return displays.first?.uuid ?? ""
    }

    var currentSpace: LiveSpace? { current(onDisplay: activeDisplayUUID) }

    // MARK: records

    func record(_ uuid: String) -> SpaceRecord? { store.value.first { $0.uuid == uuid } }

    func name(for s: LiveSpace) -> String { SpaceNaming.displayName(record(s.uuid), s) }

    func update(_ uuid: String, _ mutate: (inout SpaceRecord) -> Void) {
        var recs = store.value
        if let i = recs.firstIndex(where: { $0.uuid == uuid }) {
            mutate(&recs[i])
        } else {
            var r = SpaceRecord(uuid: uuid); mutate(&r); recs.append(r)
        }
        store.value = recs
        NotificationCenter.default.post(name: .spacesChanged, object: nil)
        StatusBarController.shared.refresh()
    }

    func flush() { store.flush() }

    func screen(forDisplay uuid: String) -> NSScreen? { NSScreen.screens.first { $0.displayUUID == uuid } }

    // MARK: JSON for CLI / state dump

    func json(_ s: LiveSpace) -> [String: Any] {
        let r = record(s.uuid)
        return [
            "uuid": s.uuid, "id": s.id, "display": s.displayUUID, "index": s.globalIndex, "indexOnDisplay": s.indexOnDisplay,
            "desktop": s.desktopNumber, "current": s.isCurrent, "fullscreen": s.isFullscreen, "name": name(for: s),
            "customName": r?.name ?? "", "color": r?.colorHex ?? "", "icon": r?.icon.stringValue ?? "",
            "layout": r?.layoutID ?? NSNull(), "arrangeOnEnter": r?.arrangeOnEnter ?? false, "hotkey": r?.hotkey ?? "",
            "timeExcluded": r?.timeExcluded ?? false,
        ]
    }

    func stateJSON() -> [String: Any] {
        [
            "activeDisplay": activeDisplayUUID,
            "displays": displays.map { d -> [String: Any] in
                ["uuid": d.uuid, "currentID": d.currentSpaceID, "spaces": d.spaces.map(json)]
            },
        ]
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("spaces list", help: "all spaces (JSON)") { [unowned self] _ in self.refresh(); return self.allSpaces.map(self.json) }
        ipc.register("space current", help: "current space on active display") { [unowned self] _ in
            self.refresh()
            guard let s = self.currentSpace else { throw IPCServer.CommandError("no current space") }
            return self.json(s)
        }
        ipc.register("space rename", help: "space rename <N|uuid|name> <name>") { [unowned self] a in
            guard let s = self.resolve(try arg(a, 0, "space")) else { throw IPCServer.CommandError("no such space") }
            let newName = a.dropFirst().joined(separator: " ")
            self.update(s.uuid) { $0.name = newName }
            return self.json(s)
        }
        ipc.register("space color", help: "space color <N> <#hex>") { [unowned self] a in
            guard let s = self.resolve(try arg(a, 0, "space")) else { throw IPCServer.CommandError("no such space") }
            let hex = try arg(a, 1, "hex")
            guard NSColor(hex: hex) != nil else { throw IPCServer.CommandError("bad color \(hex)") }
            self.update(s.uuid) { $0.colorHex = hex.uppercased() }
            return self.json(s)
        }
        ipc.register("space icon", help: "space icon <N> <emoji|sf:symbol|none>") { [unowned self] a in
            guard let s = self.resolve(try arg(a, 0, "space")) else { throw IPCServer.CommandError("no such space") }
            self.update(s.uuid) { $0.icon = SpaceIcon.parse(a.dropFirst().joined(separator: " ")) }
            return self.json(s)
        }
        ipc.register("space set", help: "space set <N> <field> <value> (arrangeOnEnter|layout|timeExcluded)") { [unowned self] a in
            guard let s = self.resolve(try arg(a, 0, "space")) else { throw IPCServer.CommandError("no such space") }
            let field = try arg(a, 1, "field"), value = a.dropFirst(2).joined(separator: " ")
            switch field {
            case "arrangeOnEnter": self.update(s.uuid) { $0.arrangeOnEnter = value == "true" || value == "on" }
            case "timeExcluded": self.update(s.uuid) { $0.timeExcluded = value == "true" || value == "on" }
            case "layout": self.update(s.uuid) { $0.layoutID = value.isEmpty || value == "none" ? nil : value }
            default: throw IPCServer.CommandError("unknown field \(field)")
            }
            return self.json(s)
        }
        ipc.register("spaces records", help: "persisted records (raw)") { [unowned self] _ in
            (try? JSONSerialization.jsonObject(with: JSONStore<[SpaceRecord]>.encoder.encode(self.records))) ?? []
        }
        ipc.register("spaces flush", help: "write spaces.json now") { [unowned self] _ in self.flush(); return true }
        ipc.register("private-api", help: "which private symbols resolved") { _ in PrivateAPI.report() }
    }
}

extension Notification.Name {
    static let spacesRekeyed = Notification.Name("spaces.rekeyed")   // userInfo["map"]: [old: new]
}

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
    var displayUUID: String? {
        guard let u = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }
    static var underMouse: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } }
    /// Primary screen (origin of global coordinate spaces).
    static var primary: NSScreen? { screens.first { $0.frame.origin == .zero } ?? screens.first }
}
