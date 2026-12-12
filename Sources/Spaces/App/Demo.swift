import AppKit
import SpacesCore

/// Demo mode for screenshots and trying the app without touching your own setup.
///
///   Spaces --demo                      six made-up Spaces, sample notes, layouts, automations and time log
///   Spaces --demo --snapshot <dir>     same, then renders each screen to <dir>/*.png and quits
///
/// Demo mode keeps its data in "~/Library/Application Support/Spaces Demo" (wiped on every --snapshot run),
/// shows a fake Space topology instead of reading the real one, never records time, never asks for
/// Accessibility and never registers a login item.
enum Demo {
    static let on = CommandLine.arguments.contains("--demo")
    static let snapshotDir: String? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count else { return nil }
        return (a[i + 1] as NSString).expandingTildeInPath
    }()

    // MARK: fake topology

    static let current = 9002
    static let spaceIDs = Array(9001...9006)
    static func uuid(_ id: Int) -> String { String(format: "D3M0%04d-0000-4000-8000-000000000000", id) }
    static var displayUUID: String { NSScreen.screens.first?.displayUUID ?? "DEMO-DISPLAY" }

    /// Same shape as SLSCopyManagedDisplaySpaces: one display, six desktops, the second one current.
    static func topology() -> [[String: Any]] {
        [[
            "Display Identifier": displayUUID,
            "Current Space": ["ManagedSpaceID": NSNumber(value: current)],
            "Spaces": spaceIDs.map { ["ManagedSpaceID": NSNumber(value: $0), "uuid": uuid($0), "type": NSNumber(value: 0)] as [String: Any] },
        ]]
    }

    // MARK: start

    static func start() {
        guard on else { return }
        Log.info("demo: on (data in \(IPC.supportDir.path))")
        SpaceManager.shared.refresh(force: true)
        seed()
        if snapshotDir != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Snapshots.run() }
        }
    }

    /// Clears the demo data folder before any store loads it (called from AppDelegate before modules start).
    static func resetIfSnapshotting() {
        guard on, snapshotDir != nil else { return }
        let dir = IPC.supportDir
        guard dir.lastPathComponent == "Spaces Demo" else { return }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @discardableResult
    static func run(_ cmd: String) -> Any? {
        let r = IPCServer.shared.dispatch(cmd.split(separator: " ").map(String.init))
        if (r["ok"] as? Bool) != true { Log.warn("demo: `\(cmd)` → \(r["error"] ?? "?")") }
        return r["result"]
    }

    /// Seeds made-up data through the app's own commands, so it goes through the same code paths as real use.
    static func seed() {
        let spaces: [(String, String, String)] = [
            ("Inbox", "#4A90D9", "sf:tray.full"),
            ("Deep work", "#E5533D", "sf:brain.head.profile"),
            ("Research", "#34A853", "sf:magnifyingglass"),
            ("Writing", "#F5A623", "✍️"),
            ("Meetings", "#9B51E0", "sf:person.2"),
            ("Personal", "#8E8E93", "🏡"),
        ]
        for (i, s) in spaces.enumerated() {
            let n = i + 1
            run("space rename \(n) \(s.0)")
            run("space color \(n) \(s.1)")
            run("space icon \(n) \(s.2)")
        }

        // Notes on the current Space (Deep work) and one elsewhere.
        if let id = run("notes new checklist 2 Outline chapter 3") as? String {
            for item in ["Pull quotes from interview notes", "Rewrite the opening", "Send draft to editor", "Book review time"] {
                run("notes add-item \(id) \(item)")
            }
            run("notes check \(id) 1 true")
            run("notes check \(id) 2 true")
        }
        if let id = run("notes new text 2") as? String {
            _ = IPCServer.shared.dispatch(["notes", "set-text", id, "Focus block until 12:30.\nPhone in the other room.\nNext: pricing section."])
        }
        run("notes new text 4 Ideas for the newsletter")

        // A custom layout used by Deep work, with an automation on entry.
        if let r = IPCServer.shared.dispatch(["layout", "create", "Focus split", "two-columns"])["result"] as? [String: Any],
           let lid = r["id"] as? String {
            run("layout assign \(lid) 2")
            run("layout set-app \(lid) 1 com.apple.TextEdit")
            run("layout set-app \(lid) 2 com.apple.Safari")
            run("space set 2 arrangeOnEnter true")
        }
        if let gid = run("auto add-group 2 enter Start focus") as? String {
            run("auto add-action \(gid) launchApp com.apple.TextEdit")
            run("auto add-action \(gid) runShortcut Focus On")
        }
        if let gid = run("auto add-group 2 exit Wrap up") as? String {
            run("auto add-action \(gid) runShortcut Focus Off")
        }
        if let gid = run("auto add-group 5 click Join call") as? String {
            run("auto add-action \(gid) openFolder /Applications")
        }
        run("space hotkey 2 ctrl+opt+cmd+2")

        // A made-up working day in the time log (oldest first).
        let day: [(Double, Int, String)] = [
            (-8.0, 1, "com.apple.mail"), (-7.5, 2, "com.apple.TextEdit"), (-5.6, 3, "com.apple.Safari"),
            (-4.9, 5, "com.apple.FaceTime"), (-4.2, 2, "com.apple.TextEdit"), (-2.6, 4, "com.apple.Notes"),
            (-1.8, 3, "com.apple.Preview"), (-1.1, 2, "com.apple.TextEdit"), (-0.3, 6, "com.apple.Music"),
        ]
        for (h, n, b) in day { run("time inject \(Int(h * 3600)) enter \(n) \(b)") }
        run("time inject -60 exit")
    }
}

extension NSScreen {
    /// The display's name as shown in the UI (a generic one in demo mode, so screenshots don't show real hardware).
    var displayName: String { Demo.on ? "Main display" : localizedName }
}

/// Renders the app's own windows to PNGs with AppKit's view caching (no Screen Recording permission needed).
enum Snapshots {
    private static var manifest: [[String: Any]] = []

    struct Step { let name: String; let open: [String]; let close: [String]; var wait: Double = 1.2 }

    static let steps: [Step] = [
        Step(name: "switcher-spaces", open: ["switcher open"], close: ["switcher close"], wait: 2.0),
        Step(name: "settings-spaces", open: ["ui settings spaces"], close: []),
        Step(name: "settings-space-page", open: ["ui settings spaces 2"], close: []),
        Step(name: "settings-windows", open: ["ui settings windows"], close: []),
        Step(name: "settings-workspaces", open: ["ui settings workspaces"], close: []),
        Step(name: "settings-time", open: ["ui settings time"], close: []),
        Step(name: "settings-shortcuts", open: ["ui settings shortcuts"], close: []),
        Step(name: "settings-general", open: ["ui settings general"], close: ["ui settings close"]),
        Step(name: "strip", open: ["strip show"], close: ["strip hide"]),
        Step(name: "notes", open: [], close: []),
    ]

    static func run() {
        guard let dir = Demo.snapshotDir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var i = 0
        func next() {
            guard i < steps.count else { finish(dir); return }
            let s = steps[i]; i += 1
            s.open.forEach { Demo.run($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + s.wait) {
                capture(s.name, dir: dir)
                s.close.forEach { Demo.run($0) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() }
            }
        }
        next()
    }

    private static func capture(_ step: String, dir: String) {
        let wins = NSApp.windows.filter { $0.isVisible && $0.frame.width > 60 && $0.frame.height > 30 && $0.className != "NSStatusBarWindow" }
        for (k, w) in wins.enumerated() {
            let base = "\(dir)/\(step)-\(k)-\(w.className)"
            if let view = w.contentView?.superview ?? w.contentView,
               let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                rep.size = view.bounds.size  // 2× pixels for Retina-sharp screenshots
                view.layoutSubtreeIfNeeded()
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: base + ".png"))
            }
            manifest.append(["step": step, "file": (base as NSString).lastPathComponent, "class": w.className,
                             "x": w.frame.minX, "y": w.frame.minY, "w": w.frame.width, "h": w.frame.height,
                             "scale": w.backingScaleFactor, "level": w.level.rawValue])
        }
        Log.info("demo: captured \(step) (\(wins.count) windows)")
    }

    private static func finish(_ dir: String) {
        if let d = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: URL(fileURLWithPath: dir + "/manifest.json"))
        }
        print("snapshots written to \(dir)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }
}
