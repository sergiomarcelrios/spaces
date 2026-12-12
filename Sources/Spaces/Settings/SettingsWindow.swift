import AppKit
import SwiftUI
import SpacesCore

/// Observable bridge from the AppKit managers to SwiftUI views.
final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var tick = 0
    private init() {
        for n in [Notification.Name.spacesChanged, .settingsChanged, .currentSpaceChanged, .modelChanged, .timeChanged] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.tick &+= 1 }
        }
    }
    var settings: AppSettings {
        get { Settings.current }
        set { Settings.current = newValue; tick &+= 1 }
    }
    func binding<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { Settings.current[keyPath: kp] }, set: { var s = Settings.current; s[keyPath: kp] = $0; self.settings = s })
    }
}

extension Notification.Name {
    /// Generic "something in a model changed" (layouts, notes, automations…) → SwiftUI refresh.
    static let modelChanged = Notification.Name("spaces.modelChanged")
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General", spaces = "Spaces", shortcuts = "Shortcuts", windows = "Windows", time = "Time",
         workspaces = "Workspaces", advanced = "Advanced", about = "About"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: return "gearshape"; case .spaces: return "square.stack.3d.up"; case .shortcuts: return "keyboard"
        case .windows: return "rectangle.split.2x2"; case .time: return "clock"; case .workspaces: return "tablecells"
        case .advanced: return "slider.horizontal.3"; case .about: return "info.circle"
        }
    }
}

final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var tab: SettingsTab = .general
    @Published var selectedSpace: String?
}

/// Other phases register tab content here.
enum SettingsTabs {
    static var views: [SettingsTab: () -> AnyView] = [:]
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var window: NSWindow?
    private static let closer = SettingsWindow()

    /// Closing releases the window and its SwiftUI tree (~30–45 MB of view state, symbol images and layout previews
    /// across the tabs); it is rebuilt on the next open. Kept alive while hidden, it never came back (Phase 12 soak).
    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === Self.window else { return }
        Self.window = nil
        DispatchQueue.main.async { w.contentView = nil; w.delegate = nil }
        // The freed tree leaves ~25 MB of empty malloc pages that still count as footprint; hand them back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Health.relieveMemory("settings closed") }
    }

    static func show(tab: SettingsTab? = nil, space: String? = nil) {
        if let tab { SettingsNav.shared.tab = tab }
        if let space { SettingsNav.shared.selectedSpace = space }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Spaces Settings"
            w.isReleasedWhenClosed = false
            w.delegate = closer
            let host = NSHostingView(rootView: SettingsRoot().environmentObject(AppModel.shared).environmentObject(SettingsNav.shared))
            host.sizingOptions = []          // pages never resize the window (a long page scrolls instead)
            w.contentView = host
            w.contentMinSize = NSSize(width: 720, height: 480)
            w.center()
            w.setFrameAutosaveName("SpacesSettings")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    static var isVisible: Bool { window?.isVisible ?? false }
    static var frame: CGRect? { window?.frame }
    static func close() { window?.close() }
    /// Resize keeping the top-left corner (tests / screenshots).
    /// Scroll the page (the widest scroll view) to the top or bottom — screenshots of long pages.
    static func scroll(toBottom: Bool) -> Bool {
        guard let root = window?.contentView else { return false }
        var found: [NSScrollView] = []
        func walk(_ v: NSView) { if let s = v as? NSScrollView { found.append(s) }; v.subviews.forEach(walk) }
        walk(root)
        guard let sv = found.max(by: { $0.frame.width < $1.frame.width }), let doc = sv.documentView else { return false }
        let clip = sv.contentView
        let y = toBottom == clip.isFlipped ? max(0, doc.frame.height - clip.bounds.height) : 0
        clip.scroll(to: NSPoint(x: 0, y: y)); sv.reflectScrolledClipView(clip)
        return true
    }

    static func resize(_ w: CGFloat, _ h: CGFloat) {
        guard let win = window else { return }
        let f = win.frame
        win.setFrame(NSRect(x: f.minX, y: f.maxY - h, width: w, height: h), display: true)
    }
}

struct SettingsRoot: View {
    @EnvironmentObject var nav: SettingsNav
    @EnvironmentObject var model: AppModel
    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: Binding(get: { nav.tab }, set: { if let t = $0 { nav.tab = t } })) { t in
                Label(t.rawValue, systemImage: t.symbol).tag(t)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch nav.tab {
                case .general: GeneralSettingsView()
                case .spaces: SpacesSettingsView()
                case .about: AboutView()
                default:
                    if let v = SettingsTabs.views[nav.tab] { v() } else { Text(nav.tab.rawValue).foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct GeneralSettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { model.settings.launchAtLogin }, set: { v in
                    model.settings.launchAtLogin = v; LoginItem.set(v)
                }))
            }
            Section("Menu bar") {
                Picker("Show", selection: model.binding(\.menuBarStyle)) {
                    Text("Icon").tag(MenuBarStyle.icon); Text("Name").tag(MenuBarStyle.name); Text("Icon and name").tag(MenuBarStyle.both)
                }.pickerStyle(.segmented)
                Toggle("Show fullscreen-app Spaces", isOn: model.binding(\.showFullscreenSpaces))
            }
            Section("Space hover") {
                Toggle("Reveal a strip of all Spaces when hovering the notch / top edge", isOn: model.binding(\.hoverStripEnabled))
                Toggle("Label Spaces in Mission Control", isOn: model.binding(\.missionControlLabels))
            }
            Section("macOS") {
                MRURow()
            }
        }
        .formStyle(.grouped)
    }
}

struct MRURow: View {
    @StateObject private var on = Box(SystemChecks.mruSpacesEnabled)
    var body: some View {
        HStack {
            Image(systemName: on.v ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(on.v ? .orange : .green)
            Text(on.v ? "“Automatically rearrange Spaces based on most recent use” is ON — Spaces order will drift."
                    : "“Automatically rearrange Spaces based on most recent use” is off.")
            Spacer()
            if on.v { Button("Turn off") { SystemChecks.disableMRUSpaces(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { on.v = SystemChecks.mruSpacesEnabled } } }
        }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Spaces").font(.largeTitle.bold())
            Text("Version \(AppDelegate.version) (\(AppDelegate.build))").foregroundStyle(.secondary)
            Text("A menu bar app for named Spaces, window layouts, notes and automations. Local only — no network, no analytics.")
            Text("Includes MIT-licensed code from InstantSpaceSwitcher (see Vendor/). Snap behaviour follows Rectangle.").font(.footnote).foregroundStyle(.secondary)
        }.padding(24)
    }
}
