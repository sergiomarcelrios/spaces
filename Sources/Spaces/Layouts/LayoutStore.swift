import AppKit
import SpacesCore

/// Layouts persisted in layouts.json (built-ins seeded, editable) + window listing/placement used by the grid,
/// layouts and Smart arrange.
final class LayoutStore {
    static let shared = LayoutStore()
    let store = Persisted<[SpaceLayout]>("layouts.json", default: SpaceLayout.builtIns)
    /// Built-in ids already offered once; a built-in added in a later version is seeded once, a deleted one stays deleted.
    private let seeded = Persisted<[String]>("layouts-seeded.json", default: ["two-columns", "two-rows", "four-quarters", "three-columns"])

    init() {
        let new = SpaceLayout.builtIns.filter { !seeded.value.contains($0.id) }
        for b in new where !store.value.contains(where: { $0.id == b.id }) { store.value.append(b) }
        if !new.isEmpty { seeded.value += new.map(\.id) }
    }

    var all: [SpaceLayout] { store.value }
    func layout(_ ref: String) -> SpaceLayout? {
        all.first { $0.id == ref } ?? all.first { $0.name.caseInsensitiveCompare(ref) == .orderedSame }
    }

    func save(_ l: SpaceLayout) {
        if let i = store.value.firstIndex(where: { $0.id == l.id }) { store.value[i] = l } else { store.value.append(l) }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
    }

    func delete(_ id: String) {
        store.value.removeAll { $0.id == id }
        for s in SpaceManager.shared.allSpaces where SpaceManager.shared.record(s.uuid)?.layoutID == id {
            SpaceManager.shared.update(s.uuid) { $0.layoutID = nil }
        }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
    }

    /// Name not used yet: "Base", "Base 2", …
    func uniqueName(_ base: String) -> String {
        var n = base, i = 2
        while all.contains(where: { $0.name == n }) { n = "\(base) \(i)"; i += 1 }
        return n
    }

    /// Spaces (uuids) whose record points at this layout.
    func spaces(using id: String) -> [String] {
        SpaceManager.shared.allSpaces.map(\.uuid).filter { SpaceManager.shared.record($0)?.layoutID == id }
    }

    func setSpaces(_ uuids: Set<String>, for id: String) {
        for s in SpaceManager.shared.allSpaces {
            let uses = SpaceManager.shared.record(s.uuid)?.layoutID == id
            if uuids.contains(s.uuid) && !uses { SpaceManager.shared.update(s.uuid) { $0.layoutID = id } }
            if !uuids.contains(s.uuid) && uses { SpaceManager.shared.update(s.uuid) { $0.layoutID = nil } }
        }
        NotificationCenter.default.post(name: .modelChanged, object: nil)
    }

    /// SpaceLayout for the current Space on a display: its own, else the default (Two columns).
    func layout(forDisplay uuid: String) -> SpaceLayout {
        if let s = SpaceManager.shared.current(onDisplay: uuid), let id = SpaceManager.shared.record(s.uuid)?.layoutID,
           let l = layout(id) { return l }
        return layout("two-columns") ?? SpaceLayout.builtIns[0]
    }
}


/// A normal window visible on a display right now (= the current Space's windows there), front to back.
struct ScreenWindow {
    let wid: CGWindowID
    let pid: pid_t
    let app: String
    let bundleID: String
    let title: String
    let frame: CGRect          // AX/CG top-left coords
}

enum ScreenWindows {
    static let minSize: CGFloat = 80
    /// Tests: when set, only these windows are listed/arranged, so integration runs never move the user's windows.
    static var testOnly: Set<CGWindowID>?
    /// Tests: apps (bundle ids) whose windows also pass the `testOnly` filter (apps a test launches itself).
    static var testBundles: Set<String> = []

    /// Bundle id of the app that owns a window.
    static func bundle(of wid: CGWindowID) -> String? {
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]],
              let pid = info.first?[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    static func list(display uuid: String? = nil) -> [ScreenWindow] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let screen = uuid.flatMap { SpaceManager.shared.screen(forDisplay: $0) }
        let sf = screen.map { CGGeo.toCG($0.frame) }
        var out: [ScreenWindow] = []
        for w in raw {
            if let only = testOnly, !only.contains(CGWindowID(w[kCGWindowNumber as String] as? Int ?? 0)) {
                guard !testBundles.isEmpty, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                      let b = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, testBundles.contains(b) else { continue }
            }
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let wid = w[kCGWindowNumber as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.width >= minSize, r.height >= minSize else { continue }
            if let sf {
                // the display holding most of the window
                let best = NSScreen.screens.max { CGGeo.toCG($0.frame).intersection(r).area < CGGeo.toCG($1.frame).intersection(r).area }
                guard best.map({ CGGeo.toCG($0.frame) }) == sf else { continue }
            }
            let app = NSRunningApplication(processIdentifier: pid)
            guard app?.activationPolicy == .regular else { continue }
            // CG window names need Screen Recording; Accessibility gives the title without it
            var title = w[kCGWindowName as String] as? String ?? ""
            if title.isEmpty, let el = WindowEngine.shared.element(for: CGWindowID(wid), pid: pid) { title = AX.title(el) }
            out.append(ScreenWindow(wid: CGWindowID(wid), pid: pid, app: app?.localizedName ?? (w[kCGWindowOwnerName as String] as? String ?? ""),
                                    bundleID: app?.bundleIdentifier ?? "", title: title, frame: r))
        }
        return out
    }

    /// Move a window into a cell rect (gap already applied). Fits inside the cell when the app rounds its size (Terminal).
    @discardableResult
    static func place(_ wid: CGWindowID, in rect: CGRect) -> CGRect? {
        guard let el = WindowEngine.shared.element(for: wid) else { return nil }
        var got = WindowEngine.shared.setFrame(el, rect, in: rect)
        // step-resizing apps can round *up*: shrink until it fits inside the cell
        // each retry asks for less than the previous request (an overshoot smaller than one step would round back up)
        var req = rect.size, tries = 0
        while let g = got, tries < 8, g.width > rect.width + 1 || g.height > rect.height + 1 {
            let ow = max(0, g.width - rect.width), oh = max(0, g.height - rect.height)
            if ow > 0 { req.width -= ow + 1 + CGFloat(tries) * 4 }
            if oh > 0 { req.height -= oh + 1 + CGFloat(tries) * 4 }
            got = WindowEngine.shared.setFrame(el, CGRect(origin: rect.origin, size: req), in: rect)
            tries += 1
        }
        if let g = got, (g.width < rect.width - 2 || g.height < rect.height - 2) {
            // center a smaller-than-cell window in its cell
            // round the origin only: growing the size by a pixel would make a step-resizing app jump a whole step
            WindowEngine.shared.setFrame(el, CGRect(x: (rect.midX - g.width / 2).rounded(.down), y: (rect.midY - g.height / 2).rounded(.down), width: g.width, height: g.height))
            got = AX.frame(el)
        }
        return got
    }

    static func json(_ w: ScreenWindow) -> [String: Any] {
        ["wid": Int(w.wid), "app": w.app, "bundleID": w.bundleID, "title": w.title, "frame": WindowEngine.shared.rectDict(w.frame)]
    }
}

extension LayoutStore {
    /// Plain apply (no learning — Smart arrange builds on this): assigned apps take their cells, the rest fill the
    /// remaining cells front-to-back. Returns wid → cell number.
    @discardableResult
    func apply(_ l: SpaceLayout, display uuid: String) -> [CGWindowID: Int] {
        guard let scr = SpaceManager.shared.screen(forDisplay: uuid) else { return [:] }
        let cells = LayoutMath.cells(l.root, in: GridGeometry.area(scr), gap: GridGeometry.gap)
        var wins = ScreenWindows.list(display: uuid)
        var result: [CGWindowID: Int] = [:]
        var free = cells
        for c in cells {
            guard let app = c.app, let i = wins.firstIndex(where: { $0.bundleID == app }) else { continue }
            ScreenWindows.place(wins[i].wid, in: c.rect); result[wins[i].wid] = c.number
            wins.remove(at: i); free.removeAll { $0.id == c.id }
        }
        for (w, c) in zip(wins, free) { ScreenWindows.place(w.wid, in: c.rect); result[w.wid] = c.number }
        Log.info("layout: applied \(l.name) on \(uuid.prefix(8)) → \(result.count) windows")
        return result
    }

    func registerCommands() {
        let ipc = IPCServer.shared
        func display(_ a: [String], _ i: Int) -> String {
            if a.count > i, let s = SpaceManager.shared.resolveDisplay(a[i]) { return s }
            return NSScreen.underMouse?.displayUUID ?? SpaceManager.shared.activeDisplayUUID
        }
        ipc.register("layout list", help: "all layouts") { _ in
            self.all.map { ["id": $0.id, "name": $0.name, "builtIn": $0.builtIn, "cells": LayoutMath.count($0.root), "spaces": self.spaces(using: $0.id)] }
        }
        ipc.register("layout show", help: "layout show <id|name> [display] — tree + cell rects") { a in
            guard let l = self.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            let scr = SpaceManager.shared.screen(forDisplay: display(a, 1))
            let cells = scr.map { LayoutMath.cells(l.root, in: GridGeometry.area($0), gap: GridGeometry.gap) } ?? []
            let tree = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(l.root))) ?? [:]
            return ["id": l.id, "name": l.name, "tree": tree,
                    "cells": cells.map { ["id": $0.id, "number": $0.number, "app": $0.app ?? "", "rect": WindowEngine.shared.rectDict($0.rect)] }]
        }
        ipc.register("layout create", help: "layout create <name> <builtin-id-to-copy> — returns id") { a in
            guard let base = self.layout(try arg(a, 1, "base")) else { throw IPCServer.CommandError("no such base layout") }
            let l = SpaceLayout(name: self.uniqueName(try arg(a, 0, "name")), root: LayoutMath.reID(base.root))
            self.save(l); return ["id": l.id, "name": l.name]
        }
        ipc.register("layout delete", help: "layout delete <id|name>") { a in
            guard let l = self.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            self.delete(l.id); return true
        }
        ipc.register("layout set-app", help: "layout set-app <layout> <cell#> <bundleID|none>") { a in
            guard var l = self.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            let cells = LayoutMath.cells(l.root, in: .init(x: 0, y: 0, width: 100, height: 100))
            let n = try argInt(a, 1, "cell")
            guard n >= 1, n <= cells.count else { throw IPCServer.CommandError("no such cell") }
            let app = try arg(a, 2, "bundleID")
            LayoutMath.setApp(&l.root, cell: cells[n - 1].id, app: app == "none" ? nil : app)
            self.save(l); return true
        }
        ipc.register("layout assign", help: "layout assign <layout|none> <space-ref> — Space uses this layout") { a in
            guard let s = SpaceManager.shared.resolve(try arg(a, 1, "space")) else { throw IPCServer.CommandError("no such space") }
            let ref = try arg(a, 0, "layout")
            let id: String? = ref == "none" ? nil : self.layout(ref)?.id
            if ref != "none" && id == nil { throw IPCServer.CommandError("no such layout") }
            SpaceManager.shared.update(s.uuid) { $0.layoutID = id }
            NotificationCenter.default.post(name: .modelChanged, object: nil)
            return true
        }
        ipc.register("layout apply", help: "layout apply <id|name> [display] — place this display's windows") { a in
            guard let l = self.layout(try arg(a, 0, "layout")) else { throw IPCServer.CommandError("no such layout") }
            return self.apply(l, display: display(a, 1)).map { ["wid": Int($0.key), "cell": $0.value] }
        }
        ipc.register("layout reset-builtins", help: "restore the built-in layouts") { _ in
            for b in SpaceLayout.builtIns { self.save(b) }; return true
        }
        ipc.register("windows test-only", help: "windows test-only <wid,wid…|off> [bundle,bundle…] — restrict listing/arranging to these windows (+ these apps' windows)") { a in
            let v = try arg(a, 0, "wids")
            ScreenWindows.testOnly = v == "off" ? nil : Set(v.split(separator: ",").compactMap { UInt32($0) })
            ScreenWindows.testBundles = v == "off" || a.count < 2 ? [] : Set(a[1].split(separator: ",").map(String.init))
            return ScreenWindows.testOnly.map { $0.map(Int.init).sorted() } ?? []
        }
        ipc.register("windows list", help: "windows list [display] — current Space's windows on a display, front to back") { a in
            ScreenWindows.list(display: display(a, 0)).map(ScreenWindows.json)
        }
        ipc.register("window place", help: "window place <wid> <cell#> [layout] [display]") { a in
            let wid = CGWindowID(try argInt(a, 0, "wid")), n = try argInt(a, 1, "cell")
            let d = display(a, 3)
            let l = a.count > 2 ? self.layout(a[2]) : (GridController.shared.isOpen ? GridController.shared.model.layout : self.layout(forDisplay: d))
            guard let l, let scr = SpaceManager.shared.screen(forDisplay: d) else { throw IPCServer.CommandError("no layout/display") }
            let cells = LayoutMath.cells(l.root, in: GridGeometry.area(scr), gap: GridGeometry.gap)
            guard n >= 1, n <= cells.count else { throw IPCServer.CommandError("no such cell") }
            return WindowEngine.shared.rectDict(ScreenWindows.place(wid, in: cells[n - 1].rect) ?? .zero)
        }
    }
}
