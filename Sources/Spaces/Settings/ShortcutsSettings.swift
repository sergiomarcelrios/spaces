import AppKit
import SwiftUI
import SpacesCore

/// Settings → Shortcuts (all global shortcuts with recorders) + per-Space hotkey section on the Space page.
enum ShortcutsSettings {
    static func install() {
        SettingsTabs.views[.shortcuts] = { AnyView(ShortcutsSettingsView()) }
        SpacePageSections.sections.append((order: 10, view: { uuid in AnyView(SpaceHotkeySection(uuid: uuid)) }))
    }
}

struct ShortcutsSettingsView: View {
    @EnvironmentObject var model: AppModel
    static let groups: [(String, [ShortcutName])] = [
        ("Spaces", [.quickSwitcher, .jumpBack, .openNotes]),
        ("Windows", [.openGrid, .smartArrange, .arrangeCurrentWindow]),
        ("Snap", [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .topLeft, .topRight, .bottomLeft, .bottomRight,
                  .firstThird, .centerThird, .lastThird, .center, .maximize, .repeatLast, .nextDisplay, .previousDisplay]),
    ]
    var body: some View {
        let _ = model.tick
        Form {
            ForEach(Self.groups, id: \.0) { g in
                Section(g.0) {
                    if g.0 == "Snap" { SnapConflictBanner() }
                    ForEach(g.1, id: \.self) { n in
                        LabeledContent(n.title) {
                            HStack {
                                if HotkeyManager.shared.failures["app." + n.rawValue] != nil {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Taken by another app")
                                }
                                HotkeyRecorder(hotkey: Shortcuts.hotkey(n)) { Shortcuts.set(n, $0); model.tick &+= 1 }
                                    .frame(width: 160)
                                Button { Shortcuts.set(n, Hotkey(n.defaultHotkey)); model.tick &+= 1 } label: { Image(systemName: "arrow.counterclockwise") }
                                    .buttonStyle(.borderless).help("Reset to default (\(Hotkey(n.defaultHotkey)?.display ?? ""))")
                            }
                        }
                    }
                }
            }
            Section("Notes") {
                LabeledContent("Dock / undock focused note") { Text("⌘⇧W").foregroundStyle(.secondary) }
            }
            Section("Quick Switcher") {
                Toggle("Show “Last Space” row at the top", isOn: model.binding(\.showLastSpaceRow))
                LabeledContent("Press the opener twice to jump back within") {
                    Stepper(String(format: "%.2f s", model.settings.doubleTapWindow), value: model.binding(\.doubleTapWindow), in: 0.2...1.0, step: 0.05)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SpaceHotkeySection: View {
    let uuid: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.tick
        let rec = SpaceManager.shared.record(uuid)
        LabeledContent("Hotkey") {
            HotkeyRecorder(hotkey: rec?.hotkey.flatMap(Hotkey.init)) { h in
                SpaceManager.shared.update(uuid) { $0.hotkey = h?.serialized }
                SpaceSwitcher.shared.registerPerSpaceHotkeys()
            }.frame(width: 160)
        }
    }
}
