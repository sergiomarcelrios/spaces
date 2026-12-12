import AppKit
import SwiftUI
import SpacesCore

/// Settings → Advanced: how Spaces are switched (automatic / Dock swipe / ⌃N shortcuts / ⌃← ⌃→),
/// a per-method test, the "Switch to Desktop N" system shortcuts with one-click enable, diagnostics, onboarding again.
enum AdvancedSettings {
    static func install() {
        SettingsTabs.views[.advanced] = { AnyView(AdvancedSettingsView()) }
        IPCServer.shared.register("switch test", help: "switch test [display] — try every switch method there and back (blocking)", onMain: false) { a in
            try SpaceSwitcher.shared.testMethods(display: a.first).mapValues { $0 ?? -1 }
        }
    }

    static let methods: [(id: String, name: String, detail: String)] = [
        ("auto", "Automatic", "Uses the fastest method that works and remembers it."),
        ("gesture", "Dock swipe gesture", "Instant, like a trackpad swipe. Works whatever the system shortcuts are."),
        ("hotkey", "⌃1 … ⌃9 shortcuts", "Presses Mission Control's “Switch to Desktop N”. Needs those shortcuts on (below)."),
        ("arrows", "⌃← / ⌃→ steps", "Steps one Space at a time. Slowest; works on any setup."),
    ]
}

extension SpaceSwitcher {
    /// Switch to another Space on the display with each method, then back. Result: method → ms (nil = failed).
    func testMethods(display ref: String?) throws -> [String: Double?] {
        let (a, b): (LiveSpace?, LiveSpace?) = IPCServer.main {
            let sm = SpaceManager.shared
            sm.refresh()
            let d = ref.flatMap { sm.resolveDisplay($0) } ?? sm.activeDisplayUUID
            let list = sm.allSpaces.filter { $0.displayUUID == d && !$0.isFullscreen }
            let cur = sm.current(onDisplay: d)
            return (cur, list.first { $0.uuid != cur?.uuid })
        }
        guard let home = a, let other = b else { throw IPCServer.CommandError("need a display with 2+ Spaces") }
        var out: [String: Double?] = [:]
        for m in Method.allCases {
            let there = switchSync(to: other, method: m, remember: false)
            Thread.sleep(forTimeInterval: 0.35)
            let back = switchSync(to: home, method: m, remember: false)
            Thread.sleep(forTimeInterval: 0.35)
            out[m.rawValue] = (there != nil && back != nil) ? ((there! + back!) / 2) : nil
            if back == nil { _ = switchSync(to: home) }   // make sure we end where we started
        }
        Log.info("switch test: \(out.map { "\($0.key)=\($0.value.map { "\(Int($0)) ms" } ?? "failed")" }.sorted().joined(separator: ", "))")
        return out
    }
}

struct AdvancedSettingsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var results = Box<[String: Double?]>([:])
    @StateObject private var testing = Box(false)
    @StateObject private var desktopKeys = Box(SymbolicHotkeys.desktopShortcutsEnabled)
    @StateObject private var copied = Box(false)

    var body: some View {
        let _ = model.tick
        let sw = SpaceSwitcher.shared
        Form {
            Section {
                Picker("Switch Spaces using", selection: model.binding(\.switchMethod)) {
                    ForEach(AdvancedSettings.methods, id: \.id) { Text($0.name).tag($0.id) }
                }
                Text(AdvancedSettings.methods.first { $0.id == model.settings.switchMethod }?.detail ?? "")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Working now") {
                    let last = sw.lastSwitch
                    let ms = (last["ms"] as? Double).map { $0 >= 0 ? "\(Int($0)) ms" : "failed" } ?? "—"
                    Text("\(Self.name(sw.workingMethod?.rawValue ?? (last["method"] as? String) ?? "")) · last switch \(ms)").foregroundStyle(.secondary)
                }
                HStack {
                    Button(testing.v ? "Testing…" : "Test each method") {
                        testing.v = true
                        DispatchQueue.global(qos: .userInitiated).async {
                            let r = (try? sw.testMethods(display: nil)) ?? [:]
                            DispatchQueue.main.async { results.v = r; testing.v = false }
                        }
                    }
                    .disabled(testing.v)
                    Spacer()
                    ForEach(SpaceSwitcher.Method.allCases, id: \.self) { m in
                        if let r = results.v[m.rawValue] {
                            Label("\(Self.name(m.rawValue)): \(r.map { "\(Int($0)) ms" } ?? "failed")",
                                  systemImage: r == nil ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(r == nil ? Color.orange : Color.green).font(.caption)
                        }
                    }
                }
                Text("The test switches to another Space on this display and back with each method.").font(.caption).foregroundStyle(.secondary)
            } header: { Text("Switching Spaces") }

            Section("Mission Control shortcuts") {
                HStack {
                    Image(systemName: desktopKeys.v ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(desktopKeys.v ? .green : .orange)
                    Text(desktopKeys.v ? "“Switch to Desktop 1–9” (⌃1 … ⌃9) are on." : "“Switch to Desktop 1–9” (⌃1 … ⌃9) are off — the ⌃N method can't work.")
                    Spacer()
                    Button(desktopKeys.v ? "Turn off" : "Turn on") {
                        let on = !desktopKeys.v
                        DispatchQueue.global().async {
                            SymbolicHotkeys.setDesktopShortcutsPersistent(on)
                            DispatchQueue.main.async { desktopKeys.v = SymbolicHotkeys.desktopShortcutsEnabled }
                        }
                    }
                }
                Text("Changes System Settings → Keyboard → Keyboard Shortcuts → Mission Control.").font(.caption).foregroundStyle(.secondary)
            }

            Section("macOS") { MRURow() }

            Section("Diagnostics") {
                HStack {
                    Button("Open log folder") { NSWorkspace.shared.open(Log.fileURL.deletingLastPathComponent()) }
                    Button(copied.v ? "Copied" : "Copy diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.diagnostics(), forType: .string)
                        copied.v = true
                    }
                    Spacer()
                    Button("Show welcome again") { OnboardingWindow.show() }
                }
            }
        }
        .formStyle(.grouped)
    }

    static func name(_ id: String) -> String {
        switch id {
        case "gesture": return "Dock swipe"; case "hotkey": return "⌃N"; case "arrows": return "⌃←/⌃→"
        case "": return "not yet known"; default: return id
        }
    }

    static func diagnostics() -> String {
        let s = Settings.current
        let lines = [
            "Spaces \(AppDelegate.version) (\(AppDelegate.build)) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Accessibility: \(Permissions.accessibility)  Screen Recording: \(Permissions.screenRecording)  Login item: \(LoginItem.statusDescription)",
            "Switch: configured \(s.switchMethod), working \(SpaceSwitcher.shared.workingMethod?.rawValue ?? "?"), last \(SpaceSwitcher.shared.lastSwitch)",
            "⌃N desktop shortcuts: \(SymbolicHotkeys.desktopShortcutsEnabled)  mru-spaces: \(SystemChecks.mruSpacesEnabled ? "ON" : "off")  separate Spaces: \(SystemChecks.separateSpaces)",
            "Displays: \(NSScreen.screens.count)  Spaces: \(SpaceManager.shared.allSpaces.count)",
        ]
        return lines.joined(separator: "\n")
    }
}
