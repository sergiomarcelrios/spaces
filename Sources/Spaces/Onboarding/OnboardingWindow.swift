import AppKit
import SwiftUI
import SpacesCore

/// First-run onboarding: welcome → Accessibility (deep link, live status) → mru-spaces off (one-click fix)
/// → Quick Switcher shortcut → Jump-back shortcut + try it → optional grid tour → done.
/// Opens on launch until finished, and whenever Accessibility is missing. Closing it counts as finished
/// (Settings → Advanced → Show welcome again brings it back).
final class OnboardingModel: ObservableObject {
    static let shared = OnboardingModel()
    @Published var step: OnboardingStep = .welcome
    @Published var ax = Permissions.accessibility
    @Published var mruOn = false
    @Published var jumpBacksAtStep = 0
    var jumpBackTried: Bool { SpaceSwitcher.shared.jumpBackCount > jumpBacksAtStep }

    func go(_ s: OnboardingStep) {
        step = s
        if s == .jumpBack { jumpBacksAtStep = SpaceSwitcher.shared.jumpBackCount }
        refresh()
        Log.info("onboarding: step \(s.rawValue)")
    }
    func refresh() {
        ax = Permissions.accessibility
        DispatchQueue.global().async { let on = SystemChecks.mruSpacesEnabled; DispatchQueue.main.async { self.mruOn = on } }
    }
}

final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()
    private var window: NSWindow?
    private var timer: Timer?

    static func show(at step: OnboardingStep? = nil) { shared.show(at: step) }
    var isVisible: Bool { window?.isVisible ?? false }

    func show(at step: OnboardingStep?) {
        let m = OnboardingModel.shared
        m.go(step ?? (Permissions.accessibility ? (window?.isVisible == true ? m.step : .welcome) : .accessibility))
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 480), styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
            w.title = "Welcome to Spaces"
            w.isReleasedWhenClosed = false
            w.delegate = self
            let host = NSHostingView(rootView: OnboardingView().environmentObject(m).environmentObject(AppModel.shared))
            host.sizingOptions = []
            w.contentView = host
            w.center()
            window = w
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in OnboardingModel.shared.refresh() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func finish() {
        var s = Settings.current; s.onboardingDone = true; Settings.current = s
        Log.info("onboarding: finished")
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil
        if !Settings.current.onboardingDone { var s = Settings.current; s.onboardingDone = true; Settings.current = s; Log.info("onboarding: closed early") }
    }

    var frame: CGRect? { window?.frame }

    static func registerCommands() {
        IPCServer.shared.register("ui onboarding", help: "ui onboarding [show [step]|next|back|finish|close|state]") { a in
            let m = OnboardingModel.shared
            switch a.first ?? "state" {
            case "show": shared.show(at: a.count > 1 ? OnboardingStep(rawValue: a[1]) : nil)
            case "next": if let n = m.step.next { m.go(n) }
            case "back": if let b = m.step.back { m.go(b) }
            case "finish": shared.finish()
            case "close": shared.window?.close()
            default: break
            }
            m.ax = Permissions.accessibility
            return ["visible": shared.isVisible, "step": m.step.rawValue, "number": m.step.number, "count": OnboardingStep.allCases.count,
                    "accessibility": m.ax, "mruOn": m.mruOn, "blocking": m.step.blocking(accessibility: m.ax, mruOn: m.mruOn),
                    "jumpBackTried": m.jumpBackTried, "done": Settings.current.onboardingDone,
                    "frame": shared.frame.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] } ?? [:]] as [String: Any]
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var m: OnboardingModel
    @EnvironmentObject var app: AppModel

    var body: some View {
        let _ = app.tick
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.self) { s in
                    Capsule().fill(s.number <= m.step.number ? Color.accentColor : Color.primary.opacity(0.15)).frame(width: s == m.step ? 22 : 8, height: 8)
                }
            }
            .padding(.top, 34)
            VStack(alignment: .leading, spacing: 14) {
                Text(m.step.title).font(.system(size: 26, weight: .bold))
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 44).padding(.top, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                if let b = m.step.back { Button("Back") { m.go(b) } }
                Spacer()
                if m.step.blocking(accessibility: m.ax, mruOn: m.mruOn) {
                    Button("Skip for now") { if let n = m.step.next { m.go(n) } }
                }
                if m.step == .done {
                    Button("Finish") { OnboardingWindow.shared.finish() }.keyboardShortcut(.defaultAction)
                } else if m.step == .gridTour {
                    Button("Not now") { m.go(.done) }
                    Button("Take the tour") {
                        m.go(.done)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { GridController.shared.startTour() }
                    }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { if let n = m.step.next { m.go(n) } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(m.step.blocking(accessibility: m.ax, mruOn: m.mruOn))
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 620, height: 480)
    }

    @ViewBuilder var content: some View {
        switch m.step {
        case .welcome:
            Text("Spaces lives in the menu bar. It names and colours your Spaces, jumps between them instantly, arranges windows on a grid, keeps notes per Space, runs automations and tracks your time.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Everything stays on this Mac — no network, no account.").foregroundStyle(.secondary)
            Text("Setup takes about a minute.").foregroundStyle(.secondary)
        case .accessibility:
            Text("Spaces needs Accessibility to switch Spaces, move windows and listen for its shortcuts.").fixedSize(horizontal: false, vertical: true)
            StatusLine(ok: m.ax, okText: "Accessibility is allowed.", badText: "Not allowed yet — turn on Spaces in the list.")
            Button("Open System Settings → Accessibility") { Permissions.requestAccessibility(); Permissions.openAccessibilityPane() }
            Text("This page updates by itself once it's on.").font(.caption).foregroundStyle(.secondary)
        case .mru:
            Text("macOS can reorder Spaces by recent use (“Automatically rearrange Spaces based on most recent use”). Spaces needs a stable order so numbers and names stay put.")
                .fixedSize(horizontal: false, vertical: true)
            StatusLine(ok: !m.mruOn, okText: "Automatic rearranging is off.", badText: "Automatic rearranging is ON.")
            if m.mruOn {
                Button("Turn it off (restarts the Dock)") { DispatchQueue.global().async { SystemChecks.disableMRUSpaces(); DispatchQueue.main.async { m.refresh() } } }
            }
        case .quickSwitcher:
            Text("Open the Quick Switcher from anywhere, type a Space's name and press Return. Press the shortcut twice to jump back.")
                .fixedSize(horizontal: false, vertical: true)
            ShortcutRow(name: .quickSwitcher)
        case .jumpBack:
            Text("One key to return to the Space you were just on.").fixedSize(horizontal: false, vertical: true)
            ShortcutRow(name: .jumpBack)
            Text("Try it: switch to another Space (⌃→ or the menu bar), then press \(Shortcuts.hotkey(.jumpBack)?.display ?? "the shortcut").")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            StatusLine(ok: m.jumpBackTried, okText: "Jump back worked.", badText: "Waiting for you to try it…", badIsWarning: false)
        case .gridTour:
            Text("Press \(Shortcuts.hotkey(.openGrid)?.display ?? "the grid shortcut") to show a grid over the screen and drop windows into its cells. A one-minute tour shows the essentials.")
                .fixedSize(horizontal: false, vertical: true)
            GridPreview(a: app.settings.gridAppearance).frame(width: 260, height: 160)
        case .done:
            Text("Spaces is in the menu bar. Your shortcuts:").fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach([ShortcutName.quickSwitcher, .jumpBack, .openGrid, .openNotes], id: \.self) { n in
                    HStack { Text(n.title).frame(width: 160, alignment: .leading); Text(Shortcuts.hotkey(n)?.display ?? "—").monospaced().foregroundStyle(.secondary) }
                }
            }
            Text("Change anything later in Settings (menu bar → Settings…).").foregroundStyle(.secondary)
        }
    }
}

private struct StatusLine: View {
    let ok: Bool, okText: String, badText: String
    var badIsWarning = true
    var body: some View {
        Label(ok ? okText : badText, systemImage: ok ? "checkmark.circle.fill" : (badIsWarning ? "exclamationmark.triangle.fill" : "hourglass"))
            .foregroundStyle(ok ? Color.green : (badIsWarning ? Color.orange : Color.secondary))
            .font(.system(size: 14, weight: .medium))
    }
}

private struct ShortcutRow: View {
    let name: ShortcutName
    @EnvironmentObject var app: AppModel
    var body: some View {
        let _ = app.tick
        HStack {
            Text(name.title)
            HotkeyRecorder(hotkey: Shortcuts.hotkey(name)) { Shortcuts.set(name, $0); app.tick &+= 1 }.frame(width: 170)
            Button("Default (\(Hotkey(name.defaultHotkey)?.display ?? ""))") { Shortcuts.set(name, Hotkey(name.defaultHotkey)); app.tick &+= 1 }
                .buttonStyle(.link)
        }
    }
}
