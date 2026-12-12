import AppKit
import SwiftUI
import SpacesCore

/// Settings → Windows → Grid: shortcut, appearance (presets or custom line width / colour / number badges / padding)
/// with a live preview, and "Show the tour again".
enum GridSettings {
    static func install() {
        WindowsSettings.sections.append((order: -1, view: { AnyView(GridSettingsSection()) }))
        let ipc = IPCServer.shared
        ipc.register("grid appearance", help: "grid appearance [preset <id> | lineWidth <n> | color <#hex> | numbers <true|false> | padding <n>]") { a in
            var s = Settings.current
            if a.count >= 2 {
                var g = s.gridAppearance
                switch a[0] {
                case "preset": guard s.applyGridPreset(a[1]) else { throw IPCServer.CommandError("unknown preset \(a[1])") }
                    Settings.current = s; return Self.json(s)
                case "lineWidth": g.lineWidth = Double(a[1]) ?? g.lineWidth
                case "color": g.colorHex = a[1]
                case "numbers": g.showNumbers = a[1] == "true"
                case "padding": g.padding = Double(a[1]) ?? g.padding
                default: throw IPCServer.CommandError("unknown field \(a[0])")
                }
                s.gridAppearance = g; Settings.current = s
            }
            return Self.json(s)
        }
    }

    static func json(_ s: AppSettings) -> [String: Any] {
        let g = s.gridAppearance
        return ["preset": s.gridPreset, "lineWidth": g.lineWidth, "color": g.colorHex, "numbers": g.showNumbers, "padding": g.padding,
                "presets": GridAppearance.presets.map(\.id)]
    }
}

struct GridSettingsSection: View {
    @EnvironmentObject var model: AppModel

    private func appearance() -> Binding<GridAppearance> {
        Binding(get: { model.settings.gridAppearance }, set: { var s = model.settings; s.gridAppearance = $0; model.settings = s })
    }

    var body: some View {
        let _ = model.tick
        let g = model.settings.gridAppearance
        let ap = appearance()
        Section("Window grid") {
            LabeledContent("Open the grid") {
                HotkeyRecorder(hotkey: Shortcuts.hotkey(.openGrid)) { Shortcuts.set(.openGrid, $0); model.tick &+= 1 }.frame(width: 160)
            }
            Picker("Appearance", selection: Binding(get: { model.settings.gridPreset == "custom" ? "custom" : g.presetID },
                                                   set: { id in var s = model.settings; if s.applyGridPreset(id) { model.settings = s } })) {
                ForEach(GridAppearance.presets, id: \.id) { Text($0.name).tag($0.id) }
                if g.presetID == "custom" { Divider(); Text("Custom").tag("custom") }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("Line width") {
                        HStack {
                            Slider(value: ap.lineWidth, in: GridAppearance.lineWidthRange, step: 1).frame(width: 150)
                            Text("\(Int(g.lineWidth)) pt").monospacedDigit().frame(width: 36, alignment: .trailing)
                        }
                    }
                    LabeledContent("Color") {
                        HStack(spacing: 6) {
                            ForEach(["#5E81F4", "#8E8E93", "#FF9F0A", "#34C759", "#FF375F", "#FFD60A", "#FFFFFF"], id: \.self) { hex in
                                Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(g.colorHex == hex ? 0.9 : 0.15), lineWidth: g.colorHex == hex ? 2 : 1))
                                    .onTapGesture { var x = g; x.colorHex = hex; ap.wrappedValue = x }
                            }
                            ColorPicker("", selection: Binding(get: { Color(hex: g.colorHex) },
                                                               set: { c in var x = g; x.colorHex = NSColor(c).hexString; ap.wrappedValue = x }),
                                        supportsOpacity: false).labelsHidden()
                        }
                    }
                    Toggle("Number badges", isOn: ap.showNumbers)
                    LabeledContent("Cell padding") {
                        HStack {
                            Slider(value: ap.padding, in: GridAppearance.paddingRange, step: 1).frame(width: 150)
                            Text("\(Int(g.padding)) px").monospacedDigit().frame(width: 36, alignment: .trailing)
                        }
                    }
                }
                GridPreview(a: g).frame(width: 200, height: 128)
            }
            HStack {
                Text("A short spotlight tour shows the first time the grid opens.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show the tour again") {
                    SettingsWindow.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { GridController.shared.startTour() }
                }
            }
        }
    }
}

/// Miniature grid in the chosen appearance (Two columns + a split right column).
struct GridPreview: View {
    let a: GridAppearance
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 1000, pad = max(2, a.padding * s * 2.2), lw = max(0.5, a.lineWidth * 0.6)
            let W = geo.size.width, H = geo.size.height, c = Color(hex: a.colorHex)
            let cells = [CGRect(x: pad, y: pad, width: W / 2 - pad * 1.5, height: H - pad * 2),
                         CGRect(x: W / 2 + pad / 2, y: pad, width: W / 2 - pad * 1.5, height: H / 2 - pad * 1.5),
                         CGRect(x: W / 2 + pad / 2, y: H / 2 + pad / 2, width: W / 2 - pad * 1.5, height: H / 2 - pad * 1.5)]
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.18)], startPoint: .top, endPoint: .bottom))
                ForEach(cells.indices, id: \.self) { i in
                    let r = cells[i]
                    RoundedRectangle(cornerRadius: 5).fill(c.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(c.opacity(0.85), lineWidth: lw))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    if a.showNumbers {
                        ZStack { Circle().fill(c.opacity(0.85)); Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(Color.label(onHex: a.colorHex)) }
                            .frame(width: 18, height: 18).offset(x: r.midX - 9, y: r.midY - 9)
                    }
                }
            }
        }
        .accessibilityIdentifier("grid-preview")
    }
}

extension Color {
    /// Black or white text, whichever reads better on the given fill.
    static func label(onHex hex: String) -> Color {
        guard let c = NSColor(hex: hex)?.usingColorSpace(.sRGB) else { return .white }
        let l = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return l > 0.6 ? .black : .white
    }
}
