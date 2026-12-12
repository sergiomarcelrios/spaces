import AppKit
import SwiftUI
import SpacesCore

/// Per-Space automation groups: store, sequential executor, On Enter / On Exit triggers from the
/// Space-change pipeline (debounced 300 ms so swiping through a Space doesn't fire it), On Click from the menu bar ▶.
final class AutomationManager {
    static let shared = AutomationManager()

    private let store = Persisted<[AutomationGroup]>("automations.json", default: [])
    private let queue = DispatchQueue(label: "spaces.automations")      // one action at a time, in order
    private var settler = SpaceSettler()
    private var pending: [String: DispatchWorkItem] = [:]               // display → debounce
    static let debounce: TimeInterval = 0.3
    /// Most recent runs, newest last (CLI + Settings).
    private(set) var runs: [[String: Any]] = []
    private var running = 0
    /// Tests: seconds to wait before triggers fire (default 300 ms).
    var debounceOverride: TimeInterval?

    var groups: [AutomationGroup] { store.value }
    func groups(space: String) -> [AutomationGroup] { store.value.filter { $0.spaceUUID == space } }
    func group(_ id: String) -> AutomationGroup? { store.value.first { $0.id == id } }

    func start() {
        for d in SpaceManager.shared.displays { if let c = SpaceManager.shared.current(onDisplay: d.uuid) { settler.seed(display: d.uuid, space: c.uuid) } }
        SpaceManager.shared.onCurrentChange.append { [weak self] c in self?.spaceChanged(display: c.display) }
        StatusMenu.spaceRowExtras.append { [weak self] s, menu in self?.menuItems(for: s, into: menu) }
        SpacePageSections.sections.append((order: 40, view: { AnyView(SpaceAutomationsSection(uuid: $0)) }))
        registerCommands()
        Workspace.shared.start()
    }

    // MARK: model

    @discardableResult
    func addGroup(space: String, name: String, trigger: AutomationGroup.Trigger, details: String = "") -> AutomationGroup {
        let g = AutomationGroup(spaceUUID: space, name: name.isEmpty ? "New Group" : name, details: details, trigger: trigger)
        store.value.append(g); changed(); return g
    }

    func updateGroup(_ id: String, _ f: (inout AutomationGroup) -> Void) {
        guard let i = store.value.firstIndex(where: { $0.id == id }) else { return }
        var g = store.value[i]; f(&g)
        guard g != store.value[i] else { return }
        store.value[i] = g; changed()
    }

    /// Insert or replace a whole group (editor sheet).
    func save(_ g: AutomationGroup) {
        if let i = store.value.firstIndex(where: { $0.id == g.id }) { store.value[i] = g } else { store.value.append(g) }
        changed()
    }

    func deleteGroup(_ id: String) { store.value.removeAll { $0.id == id }; changed() }

    @discardableResult
    func addAction(group: String, _ a: AutomationAction) -> Bool {
        guard self.group(group) != nil else { return false }
        updateGroup(group) { $0.actions.append(a) }; return true
    }

    func saveAction(group: String, _ a: AutomationAction) {
        updateGroup(group) { g in
            if let i = g.actions.firstIndex(where: { $0.id == a.id }) { g.actions[i] = a } else { g.actions.append(a) }
        }
    }

    func updateAction(group: String, _ id: String, _ f: (inout AutomationAction) -> Void) {
        updateGroup(group) { g in if let i = g.actions.firstIndex(where: { $0.id == id }) { f(&g.actions[i]) } }
    }

    func deleteAction(group: String, _ id: String) { updateGroup(group) { $0.actions.removeAll { $0.id == id } } }

    private func changed() {
        NotificationCenter.default.post(name: .modelChanged, object: nil)
        StatusBarController.shared.refresh()
    }

    // MARK: triggers

    private func spaceChanged(display d: String) {
        pending[d]?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.settle(display: d) }
        pending[d] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (debounceOverride ?? Self.debounce), execute: w)
    }

    private func settle(display d: String) {
        pending[d] = nil
        guard let cur = SpaceManager.shared.current(onDisplay: d), let r = settler.settle(display: d, current: cur.uuid) else { return }
        if let ex = r.exit { for g in groups(space: ex) where g.enabled && g.trigger == .exit { run(g, reason: "exit") } }
        for g in groups(space: r.enter) where g.enabled && g.trigger == .enter { run(g, reason: "enter") }
        // workspace arrange runs after this Space's On Enter actions (they may launch the apps it places)
        queue.async { DispatchQueue.main.async { Workspace.shared.entered(space: r.enter, display: d) } }
    }

    // MARK: executor

    /// Queue a group's enabled actions; they run one after another, each waiting for the previous to finish.
    func run(_ g: AutomationGroup, reason: String) {
        let space = SpaceManager.shared.space(uuid: g.spaceUUID)
        let spaceName = space.map { SpaceManager.shared.name(for: $0) } ?? ""
        let env = ["SPACES_SPACE_UUID": g.spaceUUID, "SPACES_SPACE_NAME": spaceName, "SPACES_TRIGGER": reason, "SPACES_GROUP": g.name]
        let actions = g.runnable
        Log.info("automation: \(reason) “\(g.name)” (\(actions.count) actions) on \(spaceName)")
        running += 1
        let started = Date()
        queue.async { [weak self] in
            var results: [[String: Any]] = []
            for a in actions {
                let t0 = Date()
                let (status, out) = Self.execute(a, env: env)
                results.append(["id": a.id, "kind": a.kind.rawValue, "status": status, "output": out,
                                "ms": Int(Date().timeIntervalSince(t0) * 1000)])
                if status != "ok" { Log.warn("automation: \(a.summary) → \(status) \(out.prefix(200))") }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.running -= 1
                self.runs.append(["group": g.id, "name": g.name, "trigger": reason, "space": g.spaceUUID,
                                  "started": started.timeIntervalSince1970, "actions": results,
                                  "ok": results.allSatisfy { ($0["status"] as? String) == "ok" }])
                if self.runs.count > 50 { self.runs.removeFirst(self.runs.count - 50) }
                NotificationCenter.default.post(name: .modelChanged, object: nil)
            }
        }
    }

    /// Runs on the executor queue. Returns (status ok|error|timeout, output/error text).
    static func execute(_ a: AutomationAction, env: [String: String]) -> (String, String) {
        let v = a.value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch a.kind {
        case .launchApp:
            guard let url = appURL(v) else { return ("error", "app not found: \(v)") }
            let sem = DispatchSemaphore(value: 0)
            var err: Error?
            let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, e in err = e; sem.signal() }
            if sem.wait(timeout: .now() + a.timeout) == .timedOut { return ("timeout", "launch timed out") }
            return err.map { ("error", $0.localizedDescription) } ?? ("ok", url.path)
        case .openFolder:
            let path = (v as NSString).expandingTildeInPath
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { return ("error", "no such folder: \(path)") }
            let ok = DispatchQueue.main.sync { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            return ok ? ("ok", path) : ("error", "Finder refused \(path)")
        case .runShortcut:
            guard !v.isEmpty else { return ("error", "no shortcut name") }
            return process("/usr/bin/shortcuts", ["run", v], env: env, timeout: a.timeout)
        case .runScript:
            guard !v.isEmpty else { return ("error", "empty script") }
            return process("/bin/zsh", ["-lc", v], env: env, timeout: a.timeout)
        }
    }

    /// Bundle id (com.apple.Safari), .app path, or app name (Safari).
    static func appURL(_ v: String) -> URL? {
        if v.hasPrefix("/") || v.hasPrefix("~") {
            let p = (v as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil
        }
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: v) { return u }
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities"] {
            let p = "\(dir)/\(v.hasSuffix(".app") ? v : v + ".app")"
            if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    static func appName(_ v: String) -> String {
        guard let u = appURL(v) else { return v }
        return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Run a child process with a timeout; output goes through a temp file (no pipe-buffer deadlock).
    static func process(_ exe: String, _ args: [String], env: [String: String], timeout: Double) -> (String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, n in n }
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-auto-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: outURL) else { return ("error", "can't create log") }
        defer { try? fh.close(); try? FileManager.default.removeItem(at: outURL) }
        p.standardOutput = fh; p.standardError = fh; p.standardInput = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do { try p.run() } catch { return ("error", error.localizedDescription) }
        let timedOut = sem.wait(timeout: .now() + max(timeout, 0.5)) == .timedOut
        if timedOut { p.terminate(); _ = sem.wait(timeout: .now() + 2) }
        var out = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.count > 2000 { out = "…" + out.suffix(2000) }
        if timedOut { return ("timeout", out.isEmpty ? "timed out after \(Int(timeout)) s" : out) }
        return p.terminationStatus == 0 ? ("ok", out) : ("error", out.isEmpty ? "exit \(p.terminationStatus)" : "exit \(p.terminationStatus): \(out)")
    }

    /// Names of the user's shortcuts (`shortcuts list`), for the action editor.
    static func shortcutNames() -> [String] {
        let (s, out) = process("/usr/bin/shortcuts", ["list"], env: [:], timeout: 10)
        guard s == "ok" else { return [] }
        return out.split(separator: "\n").map { String($0) }.filter { !$0.isEmpty }
    }

    // MARK: menu bar ▶

    private func menuItems(for s: LiveSpace, into menu: NSMenu) {
        let gs = groups(space: s.uuid).filter { $0.trigger == .click && $0.enabled }
        guard !gs.isEmpty else { return }
        if menu.items.last?.isSeparatorItem == false, !menu.items.isEmpty { menu.addItem(.separator()) }
        for g in gs {
            let mi = ClosureMenuItem(title: "▶ \(g.name)") { [weak self] in self?.run(g, reason: "click") }
            mi.toolTip = g.details.isEmpty ? g.runnable.map(\.summary).joined(separator: "\n") : g.details
            menu.addItem(mi)
        }
        if gs.count > 1 {
            menu.addItem(ClosureMenuItem(title: "▶ Run All") { [weak self] in gs.forEach { self?.run($0, reason: "click") } })
        }
    }

    // MARK: CLI

    func dict(_ g: AutomationGroup) -> [String: Any] {
        ["id": g.id, "space": g.spaceUUID, "name": g.name, "details": g.details, "trigger": g.trigger.rawValue, "enabled": g.enabled,
         "actions": g.actions.map { ["id": $0.id, "kind": $0.kind.rawValue, "value": $0.value, "enabled": $0.enabled,
                                     "timeout": $0.timeout, "summary": $0.summary] as [String: Any] }]
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        func need(_ a: [String]) throws -> AutomationGroup {
            guard let g = group(try arg(a, 0, "group")) else { throw IPCServer.CommandError("no such group") }
            return g
        }
        func trig(_ s: String) throws -> AutomationGroup.Trigger {
            guard let t = AutomationGroup.Trigger(rawValue: s) else { throw IPCServer.CommandError("trigger: enter|exit|click") }
            return t
        }
        func space(_ s: String) throws -> LiveSpace {
            let r = s == "current" ? SpaceManager.shared.currentSpace : SpaceManager.shared.resolve(s)
            guard let r else { throw IPCServer.CommandError("no such space") }
            return r
        }
        ipc.register("auto list", help: "auto list [space] — automation groups") { a in
            let s = try a.first.map { try space($0).uuid }
            return self.groups.filter { s == nil || $0.spaceUUID == s }.map(self.dict)
        }
        ipc.register("auto add-group", help: "auto add-group <space|current> <enter|exit|click> <name…> — returns id") { a in
            let s = try space(try arg(a, 0, "space")); let t = try trig(try arg(a, 1, "trigger"))
            return self.addGroup(space: s.uuid, name: a.dropFirst(2).joined(separator: " "), trigger: t).id
        }
        ipc.register("auto set-group", help: "auto set-group <id> <name|details|trigger|enabled> <value…>") { a in
            let g = try need(a); let f = try arg(a, 1, "field"); let v = a.dropFirst(2).joined(separator: " ")
            switch f {
            case "name": self.updateGroup(g.id) { $0.name = v }
            case "details": self.updateGroup(g.id) { $0.details = v }
            case "trigger": let t = try trig(v); self.updateGroup(g.id) { $0.trigger = t }
            case "enabled": self.updateGroup(g.id) { $0.enabled = v == "true" || v == "on" }
            default: throw IPCServer.CommandError("field: name|details|trigger|enabled")
            }
            return self.dict(self.group(g.id)!)
        }
        ipc.register("auto add-action", help: "auto add-action <group> <launchApp|openFolder|runShortcut|runScript> <value…> — returns id") { a in
            let g = try need(a)
            guard let k = AutomationAction.Kind(rawValue: try arg(a, 1, "kind")) else { throw IPCServer.CommandError("bad kind") }
            let act = AutomationAction(kind: k, value: a.dropFirst(2).joined(separator: " "))
            self.addAction(group: g.id, act); return act.id
        }
        ipc.register("auto set-action", help: "auto set-action <group> <action> <enabled|value|timeout> <value…>") { a in
            let g = try need(a); let id = try arg(a, 1, "action"); let f = try arg(a, 2, "field"); let v = a.dropFirst(3).joined(separator: " ")
            guard g.actions.contains(where: { $0.id == id }) else { throw IPCServer.CommandError("no such action") }
            switch f {
            case "enabled": self.updateAction(group: g.id, id) { $0.enabled = v == "true" || v == "on" }
            case "value": self.updateAction(group: g.id, id) { $0.value = v }
            case "timeout": self.updateAction(group: g.id, id) { $0.timeout = Double(v) ?? $0.timeout }
            default: throw IPCServer.CommandError("field: enabled|value|timeout")
            }
            return self.dict(self.group(g.id)!)
        }
        ipc.register("auto move-action", help: "auto move-action <group> <action> <up|down>") { a in
            let g = try need(a); let id = try arg(a, 1, "action"); let d = try arg(a, 2, "dir") == "up" ? -1 : 1
            var moved = false
            self.updateGroup(g.id) { moved = $0.move(id, by: d) }
            return ["moved": moved]
        }
        ipc.register("auto delete-action", help: "auto delete-action <group> <action>") { a in
            let g = try need(a); self.deleteAction(group: g.id, try arg(a, 1, "action")); return self.dict(self.group(g.id)!)
        }
        ipc.register("auto delete-group", help: "auto delete-group <id>") { a in let g = try need(a); self.deleteGroup(g.id); return true }
        ipc.register("auto run", help: "auto run <group> — run now (as On Click)") { a in let g = try need(a); self.run(g, reason: "click"); return true }
        ipc.register("auto runs", help: "auto runs [n] — recent runs, newest last") { a in
            Array(self.runs.suffix(Int(a.first ?? "") ?? 10))
        }
        ipc.register("auto state", help: "auto state — settled Space per display, pending triggers, running groups") { _ in
            ["settled": self.settler.settled, "pending": Array(self.pending.keys), "running": self.running,
             "debounce": self.debounceOverride ?? Self.debounce] as [String: Any]
        }
        ipc.register("auto debounce", help: "auto debounce <seconds|default> — tests") { a in
            let v = try arg(a, 0, "seconds"); self.debounceOverride = v == "default" ? nil : Double(v); return self.debounceOverride ?? Self.debounce
        }
        ipc.register("auto shortcuts", help: "auto shortcuts — names from `shortcuts list`", onMain: false) { _ in Self.shortcutNames() }
        ipc.register("menubar invoke", help: "menubar invoke <title> [submenu title…] — perform a dropdown item (path from the top)") { a in
            guard !a.isEmpty else { throw IPCServer.CommandError("missing <title>") }
            var menu = NSMenu()
            for b in StatusBarController.shared.menuBuilders { b(menu) }
            for (i, t) in a.enumerated() {
                guard let idx = menu.items.firstIndex(where: { $0.title == t || $0.identifier?.rawValue == t || $0.attributedTitle?.string == t }) else { throw IPCServer.CommandError("no item “\(t)”") }
                if i == a.count - 1 { menu.performActionForItem(at: idx); return true }
                guard let sub = menu.items[idx].submenu else { throw IPCServer.CommandError("“\(t)” has no submenu") }
                menu = sub
            }
            return false
        }
    }
}
