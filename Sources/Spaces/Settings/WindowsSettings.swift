import SwiftUI
import SpacesCore

/// Settings → Windows. Sections are appended by the window features (move-to-Space here; snap/grid/layouts later).
enum WindowsSettings {
    static var sections: [(order: Int, view: () -> AnyView)] = []
    static func install() {
        SettingsTabs.views[.windows] = { AnyView(WindowsSettingsView()) }
        sections.append((order: 0, view: { AnyView(MoveToSpaceSettings()) }))
    }
}

struct WindowsSettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.tick
        Form {
            ForEach(Array(WindowsSettings.sections.sorted { $0.order < $1.order }.enumerated()), id: \.offset) { _, s in s.view() }
        }
        .formStyle(.grouped)
    }
}

struct MoveToSpaceSettings: View {
    @EnvironmentObject var model: AppModel
    static let mods = [("shift", "⇧ Shift"), ("ctrl", "⌃ Control"), ("alt", "⌥ Option"), ("cmd", "⌘ Command")]
    var body: some View {
        Section("Move window to another Space") {
            Picker("While dragging a window, hold", selection: model.binding(\.moveToSpaceModifier)) {
                ForEach(Self.mods, id: \.0) { Text($0.1).tag($0.0) }
            }
            Toggle("Click-to-pin: tap the key once to keep the Spaces bar open", isOn: model.binding(\.moveToSpaceClickToPin))
            Text("Hover a Space in the bar, then release the key (or tap again / drop) — the window comes along. Esc cancels.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
