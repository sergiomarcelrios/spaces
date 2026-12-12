import AppKit
import SwiftUI
import SpacesCore

/// Extra per-Space sections contributed by later phases (hotkey, layout, automations, notes).
enum SpacePageSections {
    static var sections: [(order: Int, view: (String) -> AnyView)] = []
}

struct SpacesSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var nav: SettingsNav
    var body: some View {
        let sm = SpaceManager.shared
        let _ = model.tick
        HSplitView {
            List(selection: Binding(get: { nav.selectedSpace }, set: { nav.selectedSpace = $0 })) {
                ForEach(Array(sm.displays.enumerated()), id: \.element.uuid) { di, d in
                    Section(sm.screen(forDisplay: d.uuid)?.displayName ?? "Display \(di + 1)") {
                        ForEach(d.spaces.filter { !$0.isFullscreen }, id: \.uuid) { s in
                            SpaceRow(space: s).tag(Optional(s.uuid))
                        }
                    }
                }
            }
            .frame(minWidth: 200, maxWidth: 260)
            Group {
                if let u = nav.selectedSpace ?? sm.currentSpace?.uuid, sm.space(uuid: u) != nil {
                    ScrollView { SpacePage(uuid: u).padding(20) }
                } else {
                    Text("Select a Space").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SpaceBadge: View {
    let number: Int
    let colorHex: String
    var size: CGFloat = 20
    var body: some View {
        Text(number > 0 ? "\(number)" : "F")
            .font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(Circle().fill(Color(hex: colorHex)))
    }
}

struct SpaceIconView: View {
    let icon: SpaceIcon
    let colorHex: String
    var size: CGFloat = 14
    var body: some View {
        switch icon {
        case .emoji(let e): Text(e).font(.system(size: size))
        case .symbol(let s): Image(systemName: s).font(.system(size: size, weight: .semibold)).foregroundStyle(Color(hex: colorHex))
        case .none: EmptyView()
        }
    }
}

struct SpaceRow: View {
    let space: LiveSpace
    var body: some View {
        let sm = SpaceManager.shared
        let rec = sm.record(space.uuid)
        HStack(spacing: 8) {
            SpaceBadge(number: space.globalIndex, colorHex: rec?.colorHex ?? "")
            SpaceIconView(icon: rec?.icon ?? .none, colorHex: rec?.colorHex ?? "")
            Text(sm.name(for: space))
            Spacer()
            if space.isCurrent { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
        }
    }
}

/// Space page: name, color, icon (+ sections from later phases). Used by Settings and the Quick Switcher (⌘↩).
struct SpacePage: View {
    let uuid: String
    @EnvironmentObject var model: AppModel
    @StateObject private var name = Box("")
    @StateObject private var symbolQuery = Box("")

    static let symbols = ["house", "briefcase", "envelope", "message", "terminal", "chevron.left.forwardslash.chevron.right",
                          "paintbrush", "music.note", "film", "gamecontroller", "book", "doc.text", "folder", "globe",
                          "cart", "dollarsign.circle", "chart.bar", "calendar", "person.2", "phone", "camera", "photo",
                          "hammer", "wrench.and.screwdriver", "gearshape", "star", "heart", "flame", "bolt", "leaf",
                          "moon", "sun.max", "cloud", "airplane", "car", "graduationcap", "brain", "lightbulb", "flag", "bell"]
    static let emojis = ["🏠", "💼", "📧", "💬", "💻", "🎨", "🎵", "🎬", "🎮", "📚", "📝", "📁", "🌐", "🛒", "💰", "📈",
                         "📅", "👥", "📞", "📷", "🔧", "⚙️", "⭐️", "❤️", "🔥", "⚡️", "🌿", "🌙", "☀️", "✈️", "🚗", "🎓",
                         "🧠", "💡", "🚩", "🔔", "🧪", "🍿", "🏃", "🧘"]

    var body: some View {
        let sm = SpaceManager.shared
        let _ = model.tick
        let rec = sm.record(uuid) ?? SpaceRecord(uuid: uuid)
        let live = sm.space(uuid: uuid)
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                SpaceBadge(number: live?.globalIndex ?? 0, colorHex: rec.colorHex, size: 28)
                SpaceIconView(icon: rec.icon, colorHex: rec.colorHex, size: 22)
                Text(live.map { sm.name(for: $0) } ?? "Space").font(.title2.bold())
                Spacer()
                if live?.isCurrent == true { Text("Current").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(.quaternary)) }
            }
            LabeledContent("Name") {
                TextField(live.map { "Desktop \($0.desktopNumber)" } ?? "Name", text: $name.v)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { sm.update(uuid) { $0.name = name.v } }
                    .onChange(of: name.v) { _, v in sm.update(uuid) { $0.name = v } }
            }
            LabeledContent("Color") {
                HStack(spacing: 6) {
                    ForEach(SpaceNaming.palette, id: \.self) { hex in
                        Circle().fill(Color(hex: hex)).frame(width: 20, height: 20)
                            .overlay(Circle().stroke(Color.primary, lineWidth: rec.colorHex.uppercased() == hex.uppercased() ? 2 : 0))
                            .onTapGesture { sm.update(uuid) { $0.colorHex = hex } }
                    }
                    ColorPicker("", selection: Binding(get: { Color(hex: rec.colorHex) },
                                                       set: { c in sm.update(uuid) { $0.colorHex = NSColor(c).hexString } }))
                        .labelsHidden()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Icon")
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("None") { sm.update(uuid) { $0.icon = .none } }
                        TextField("Emoji or SF Symbol name", text: $symbolQuery.v).textFieldStyle(.roundedBorder).frame(width: 200)
                            .onSubmit { sm.update(uuid) { $0.icon = SpaceIcon.parse(symbolQuery.v) } }
                    }
                    iconGrid(Self.emojis.map { SpaceIcon.emoji($0) }, rec: rec)
                    iconGrid(Self.symbols.filter { symbolQuery.v.isEmpty || $0.contains(symbolQuery.v.lowercased()) }.map { SpaceIcon.symbol($0) }, rec: rec)
                }
            }
            ForEach(Array(SpacePageSections.sections.sorted { $0.order < $1.order }.enumerated()), id: \.offset) { _, s in
                s.view(uuid)
            }
        }
        .onAppear { name.v = rec.name }
        .onChange(of: uuid) { _, u in name.v = sm.record(u)?.name ?? "" }
    }

    func iconGrid(_ icons: [SpaceIcon], rec: SpaceRecord) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 4), count: 10), spacing: 4) {
            ForEach(icons, id: \.stringValue) { ic in
                SpaceIconView(icon: ic, colorHex: rec.colorHex, size: 15)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(rec.icon == ic ? Color.accentColor.opacity(0.3) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { SpaceManager.shared.update(uuid) { $0.icon = ic } }
            }
        }
    }
}
