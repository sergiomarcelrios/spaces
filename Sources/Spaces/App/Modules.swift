import AppKit

/// Central list of feature modules (each phase adds its install here).
enum Modules {
    static func register() {
        _ = PrivateAPI.report()
        _ = AppModel.shared
        StatusMenu.install()
        SpaceManager.shared.start()
        SystemChecks.register()
        Shortcuts.registerCommands()
        SpaceSwitcher.shared.start()
        QuickSwitcher.shared.start()
        ShortcutsSettings.install()
        SpaceMover.registerCommands()
        MCLabels.shared.start()
        EventTap.shared.registerCommands()
        HoverStrip.shared.start()
        MoveToSpaceBar.shared.start()
        WindowsSettings.install()
        WindowEngine.shared.start()
        DragTiling.shared.start()
        LayoutStore.shared.registerCommands()
        GridController.shared.start()
        LayoutEditor.install()
        SmartArranger.shared.start()
        NotesManager.shared.start()
        AutomationManager.shared.start()
        AutomationUI.registerCommands()
        TimeTracker.shared.start()
        GridSettings.install()
        Health.shared.start()
        AdvancedSettings.install()
        OnboardingWindow.registerCommands()
        registerStateDump()
        registerUICommands()
    }

    /// `state dump` aggregates every module's state.
    static var stateProviders: [String: () -> Any] = [:]

    static func registerStateDump() {
        stateProviders["spaces"] = { SpaceManager.shared.stateJSON() }
        stateProviders["settings"] = {
            (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings.current))) ?? [:]
        }
        IPCServer.shared.register("state dump", help: "full JSON state") { _ in
            var out: [String: Any] = [:]
            for (k, f) in stateProviders { out[k] = f() }
            return out
        }
        IPCServer.shared.register("settings set", help: "settings set <key> <json-value>") { a in
            let key = try arg(a, 0, "key"), raw = a.dropFirst().joined(separator: " ")
            var dict = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings.current))) as! [String: Any]
            dict[key] = (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: [.fragmentsAllowed])) ?? raw
            Settings.current = try JSONDecoder().decode(type(of: Settings.current), from: JSONSerialization.data(withJSONObject: dict))
            return dict[key] ?? NSNull()
        }
    }

    static func registerUICommands() {
        let ipc = IPCServer.shared
        ipc.register("ui settings", help: "ui settings [tab] [space] — open Settings") { a in
            SettingsWindow.show(tab: a.first.flatMap { t in SettingsTab.allCases.first { $0.rawValue.lowercased() == t.lowercased() } },
                                space: a.count > 1 ? SpaceManager.shared.resolve(a[1])?.uuid : nil)
            return ["visible": SettingsWindow.isVisible, "tab": SettingsNav.shared.tab.rawValue, "frame": SettingsWindow.frame.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] } ?? [:]]
        }
        ipc.register("ui settings state") { _ in ["visible": SettingsWindow.isVisible, "tab": SettingsNav.shared.tab.rawValue] }
        ipc.register("ui settings resize", help: "ui settings resize <w> <h>") { a in
            SettingsWindow.resize(CGFloat(Double(try arg(a, 0, "w")) ?? 820), CGFloat(Double(try arg(a, 1, "h")) ?? 600))
            return ["frame": SettingsWindow.frame.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] } ?? [:]]
        }
        ipc.register("ui settings scroll", help: "ui settings scroll <top|bottom>") { a in SettingsWindow.scroll(toBottom: (a.first ?? "bottom") == "bottom") }
        ipc.register("ui settings close") { _ in SettingsWindow.close(); return true }
        ipc.register("menubar refresh") { _ in StatusBarController.shared.refresh(); return StatusBarController.shared.item.button?.attributedTitle.string ?? "" }
    }
}
