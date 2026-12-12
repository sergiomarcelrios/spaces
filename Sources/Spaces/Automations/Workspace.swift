import AppKit
import SwiftUI
import SpacesCore

/// "Arrange when I enter this Space": on entry, launch the layout's assigned apps that
/// aren't running, wait (≤5 s) for their windows, bring them onto this display, then Smart arrange.
final class Workspace {
    static let shared = Workspace()
    static let waitLimit: TimeInterval = 5
    /// Last arrange-on-enter report (CLI).
    private(set) var last: [String: Any] = [:]
    private var generation = 0

    func start() {
        SettingsTabs.views[.workspaces] = { AnyView(WorkspacesSettingsView()) }
        registerCommands()
    }

    /// Bundle ids assigned to the cells of a layout, in cell order.
    static func assignedApps(_ l: SpaceLayout) -> [String] {
        var seen = Set<String>()
        return LayoutMath.cells(l.root, in: CGRect(x: 0, y: 0, width: 1000, height: 1000), gap: 0)
            .compactMap(\.app).filter { seen.insert($0).inserted }
    }

    static func layout(forSpace uuid: String) -> SpaceLayout {
        if let id = SpaceManager.shared.record(uuid)?.layoutID, let l = LayoutStore.shared.layout(id) { return l }
        return LayoutStore.shared.layout("two-columns") ?? SpaceLayout.builtIns[0]
    }

    /// Called (main thread) once a display has settled on `space`, after its On Enter automations ran.
    func entered(space uuid: String, display d: String) {
        guard SpaceManager.shared.record(uuid)?.arrangeOnEnter == true else { return }
        run(space: uuid, display: d, reason: "enter")
    }

    func run(space uuid: String, display d: String, reason: String) {
        generation += 1
        let gen = generation
        let l = Self.layout(forSpace: uuid)
        let apps = Self.assignedApps(l)
        let missing = apps.filter { NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        var launched: [String] = [], failed: [String] = []
        for b in missing {
            guard let url = AutomationManager.appURL(b) else { failed.append(b); continue }
            let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, e in if let e { Log.warn("workspace: launch \(b): \(e.localizedDescription)") } }
            launched.append(b)
        }
        Log.info("workspace: \(reason) \(uuid.prefix(8)) layout \(l.id) launching \(launched)")
        last = ["space": uuid, "display": d, "layout": l.id, "reason": reason, "apps": apps, "launched": launched,
                "failed": failed, "state": "waiting", "started": Date().timeIntervalSince1970]
        let t0 = Date()
        func poll() {
            guard gen == self.generation else { return }
            let waiting = launched.filter { Self.windows(of: $0).isEmpty }
            if !waiting.isEmpty, Date().timeIntervalSince(t0) < Self.waitLimit {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { poll() }
                return
            }
            self.finish(space: uuid, display: d, layout: l, launched: launched, timedOut: waiting, waited: Date().timeIntervalSince(t0))
        }
        poll()
    }

    private func finish(space uuid: String, display d: String, layout l: SpaceLayout, launched: [String], timedOut: [String], waited: TimeInterval) {
        last["waited"] = (waited * 100).rounded() / 100
        last["timedOut"] = timedOut
        guard SpaceManager.shared.current(onDisplay: d)?.uuid == uuid else {
            last["state"] = "skipped: left the Space"; return
        }
        // new windows open on whichever display was active: bring the ones we launched here
        var moved: [Int] = []
        if let scr = SpaceManager.shared.screen(forDisplay: d) {
            let area = GridGeometry.area(scr)
            for b in launched {
                for (wid, f) in Self.windows(of: b) where !area.intersects(f) || area.intersection(f).area < f.area / 2 {
                    let r = CGRect(x: area.minX + 40, y: area.minY + 40, width: min(f.width, area.width - 80), height: min(f.height, area.height - 80))
                    ScreenWindows.place(wid, in: r); moved.append(Int(wid))
                }
            }
        }
        last["movedHere"] = moved
        let r = SmartArranger.shared.arrange(layout: l, display: d, swapButtons: false)
        last["state"] = "arranged"
        last["arranged"] = r["placement"] ?? [:]
        Log.info("workspace: arranged \(uuid.prefix(8)) after \(String(format: "%.2f", waited)) s")
    }

    /// On-screen normal windows of an app (any display), CG frames.
    static func windows(of bundle: String) -> [(CGWindowID, CGRect)] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map(\.processIdentifier))
        guard !pids.isEmpty else { return [] }
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let wid = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            return r.width >= ScreenWindows.minSize && r.height >= ScreenWindows.minSize ? (CGWindowID(wid), r) : nil
        }
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("workspace last", help: "workspace last — last arrange-on-enter report") { _ in self.last }
        ipc.register("workspace run", help: "workspace run [space|current] — launch missing apps + arrange now") { a in
            let s = a.first.flatMap { $0 == "current" ? nil : SpaceManager.shared.resolve($0) } ?? SpaceManager.shared.currentSpace
            guard let s else { throw IPCServer.CommandError("no such space") }
            self.run(space: s.uuid, display: s.displayUUID, reason: "manual"); return self.last
        }
        ipc.register("workspace table", help: "workspace table — the Workspaces page rows") { _ in
            WorkspaceRow.all().map { r in
                ["space": r.uuid, "name": r.name, "display": r.display, "layout": r.layoutName, "apps": r.apps,
                 "automations": r.automations, "notes": r.notes, "arrangeOnEnter": r.arrangeOnEnter] as [String: Any]
            }
        }
    }
}

/// One row of Settings → Workspaces.
struct WorkspaceRow: Identifiable {
    let uuid: String, name: String, display: String, colorHex: String, icon: SpaceIcon
    let layoutName: String, apps: [String], automations: String, notes: Int, arrangeOnEnter: Bool, current: Bool
    var id: String { uuid }

    static func all() -> [WorkspaceRow] {
        let sm = SpaceManager.shared
        var out: [WorkspaceRow] = []
        for (di, d) in sm.displays.enumerated() {
            let dn = sm.screen(forDisplay: d.uuid)?.displayName ?? "Display \(di + 1)"
            for s in d.spaces where !s.isFullscreen {
                let rec = sm.record(s.uuid)
                let l = rec?.layoutID.flatMap { LayoutStore.shared.layout($0) }
                let gs = AutomationManager.shared.groups(space: s.uuid)
                let counts = AutomationGroup.Trigger.allCases.compactMap { t -> String? in
                    let n = gs.filter { $0.trigger == t }.count
                    return n == 0 ? nil : "\(n) \(t.label.replacingOccurrences(of: "On ", with: ""))"
                }
                out.append(WorkspaceRow(uuid: s.uuid, name: sm.name(for: s), display: dn, colorHex: rec?.colorHex ?? "",
                                        icon: rec?.icon ?? .none, layoutName: l?.name ?? "—",
                                        apps: l.map { Workspace.assignedApps($0).map(AutomationManager.appName) } ?? [],
                                        automations: counts.isEmpty ? "—" : counts.joined(separator: ", "),
                                        notes: NotesManager.shared.notes.filter { $0.spaceUUID == s.uuid }.count,
                                        arrangeOnEnter: rec?.arrangeOnEnter ?? false, current: s.isCurrent))
            }
        }
        return out
    }
}
