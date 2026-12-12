import AppKit
import SwiftUI
import SpacesCore

/// An action row in the Quick Switcher Windows tab (filled by the windows phases).
struct QSAction: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    var tint: Color = .accentColor
    /// Run immediately (closes the switcher) …
    var run: (() -> Void)?
    /// … or open a page inside the switcher.
    var page: (() -> AnyView)?
    /// … or open a list page (↑↓ + Return, or click).
    var items: (() -> [QSPageItem])?
}

/// A row on a Windows-tab list page.
struct QSPageItem: Identifiable {
    let id: String
    let title: String
    var subtitle = ""
    var symbol = "circle"
    var section = ""
    var checked = false
    var tint: Color = .accentColor
    /// Close the switcher (restoring focus) before running.
    var closes = true
    let run: () -> Void
}

enum QSRow: Identifiable {
    case lastSpace(LiveSpace)
    case space(LiveSpace)
    case action(QSAction)
    var id: String {
        switch self {
        case .lastSpace(let s): return "last-" + s.uuid
        case .space(let s): return s.uuid
        case .action(let a): return "action-" + a.id
        }
    }
}

final class QSModel: ObservableObject {
    enum Tab: String { case spaces, windows }
    enum Page: Equatable { case space(String), action(String) }
    @Published var query = ""
    @Published var tab: Tab = .spaces
    @Published var selection = 0
    @Published var page: Page?
    @Published var pageSelection = 0
    var pageItems: [QSPageItem] {
        guard case .action(let id)? = page, let a = QuickSwitcher.windowActions().first(where: { $0.id == id }), let f = a.items else { return [] }
        return f()
    }
    @Published var tick = 0

    var rows: [QSRow] {
        switch tab {
        case .spaces:
            let sm = SpaceManager.shared
            let spaces = sm.allSpaces.filter { !$0.isFullscreen || Settings.current.showFullscreenSpaces }
            let filtered = FuzzySearch.filter(spaces, query: query) { sm.name(for: $0) }
            var r: [QSRow] = []
            if query.isEmpty, Settings.current.showLastSpaceRow, let last = SpaceSwitcher.shared.previousSpace {
                r.append(.lastSpace(last))
            }
            return r + filtered.map { .space($0) }
        case .windows:
            let acts = QuickSwitcher.windowActions()
            return FuzzySearch.filter(acts, query: query) { $0.title }.map { .action($0) }
        }
    }

    var selectedRow: QSRow? { rows[safe: selection] }
    var selectedSpace: LiveSpace? {
        switch selectedRow { case .space(let s), .lastSpace(let s): return s; default: return nil }
    }
}

final class QSPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Spotlight-like floating switcher.
final class QuickSwitcher: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = QuickSwitcher()

    /// Hooks for later phases.
    static var windowActions: () -> [QSAction] = { [] }
    /// Display the switcher was last shown on (Windows-tab actions act there).
    private(set) var shownDisplay = ""
    static var onNewChecklist: (String) -> Void = { _ in NSSound.beep() }
    static var onToggleNotes: () -> Void = { NSSound.beep() }

    let model = QSModel()
    private var panel: QSPanel!
    private var field: NSTextField!
    private var monitor: Any?
    private var previousApp: NSRunningApplication?
    private(set) var openedAt = Date.distantPast
    private(set) var lastAction = ""
    let width: CGFloat = 600

    var isVisible: Bool { panel?.isVisible ?? false }

    func start() {
        build()
        Shortcuts.bind(.quickSwitcher) { [weak self] in self?.openerPressed() }
        StatusMenu.actionSections.insert({ m in
            let mi = ClosureMenuItem(title: "Quick Switcher") { QuickSwitcher.shared.show() }
            if let h = Shortcuts.hotkey(.quickSwitcher) { mi.toolTip = h.display }
            m.addItem(mi)
        }, at: 0)
        registerCommands()
        for n in [Notification.Name.spacesChanged, .currentSpaceChanged, .settingsChanged, .modelChanged] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.model.tick &+= 1; self.clampSelection(); self.resize()
            }
        }
    }

    private func build() {
        let p = QSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
                        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        p.delegate = self
        p.title = "Quick Switcher"

        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.state = .active
        fx.blendingMode = .behindWindow
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.layer?.masksToBounds = true

        let f = NSTextField()
        f.placeholderString = "Jump to Space…"
        f.font = .systemFont(ofSize: 22, weight: .regular)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.delegate = self
        f.cell?.usesSingleLineMode = true
        f.setAccessibilityIdentifier("qs-search")
        field = f

        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 18, weight: .regular)

        let host = NSHostingView(rootView: QuickSwitcherView().environmentObject(model).environmentObject(AppModel.shared))
        host.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [icon, f])
        header.orientation = .horizontal
        header.spacing = 10
        header.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 10, right: 16)
        let sep = NSBox(); sep.boxType = .separator

        let stack = NSStackView(views: [header, sep, host])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor), sep.widthAnchor.constraint(equalTo: stack.widthAnchor),
            host.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        p.contentView = fx
        panel = p
    }

    // MARK: open / close

    func openerPressed() {
        if isVisible {
            if Date().timeIntervalSince(openedAt) < Settings.current.doubleTapWindow {
                lastAction = "double-tap-jump-back"
                close(restoreFocus: false)
                SpaceSwitcher.shared.jumpBack()
            } else {
                close(restoreFocus: true)
            }
        } else {
            show()
        }
    }

    func show(tab: QSModel.Tab = .spaces) {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { previousApp = front }
        SpaceManager.shared.refresh()
        model.query = ""
        model.tab = tab
        model.page = nil
        model.selection = 0
        model.tick &+= 1
        field.stringValue = ""
        updatePlaceholder()
        resize(reposition: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        shownDisplay = panel.screen?.displayUUID ?? NSScreen.underMouse?.displayUUID ?? ""
        openedAt = Date()
        installMonitor()
        lastAction = "open"
    }

    func close(restoreFocus: Bool) {
        guard isVisible else { return }
        removeMonitor()
        panel.orderOut(nil)
        if restoreFocus, let p = previousApp, !p.isTerminated {
            p.activate()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Click elsewhere → dismiss (focus already moved to whatever was clicked)
        if model.page == nil { close(restoreFocus: false) }
    }

    private var screen: NSScreen {
        NSScreen.underMouse ?? SpaceManager.shared.screen(forDisplay: SpaceManager.shared.activeDisplayUUID) ?? NSScreen.main!
    }

    func resize(reposition: Bool = false) {
        let rows = model.rows.count
        let listH: CGFloat
        if model.page != nil { listH = 460 } else { listH = CGFloat(min(max(rows, 1), 9)) * 40 + 44 }
        let h = 62 + listH
        let sf = reposition ? screen.visibleFrame : (panel.screen?.visibleFrame ?? screen.visibleFrame)
        var frame = panel.frame
        frame.size = NSSize(width: width, height: h)
        if reposition || !isVisible {
            frame.origin.x = sf.midX - width / 2
            frame.origin.y = sf.maxY - sf.height * 0.22 - h
        } else {
            frame.origin.y = panel.frame.maxY - h   // grow downward
        }
        panel.setFrame(frame, display: true)
    }

    private func updatePlaceholder() {
        field.placeholderString = model.tab == .spaces ? "Jump to Space…" : "Window actions…"
    }

    private func clampSelection() {
        let n = model.rows.count
        if model.selection >= n { model.selection = max(0, n - 1) }
    }

    // MARK: input

    func controlTextDidChange(_ obj: Notification) {
        model.query = field.stringValue
        model.selection = 0
        resize()
    }

    private func installMonitor() {
        removeMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.isVisible, e.window === self.panel else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Returns true if consumed. Exposed for CLI (`switcher key`).
    @discardableResult
    func handle(_ e: NSEvent) -> Bool {
        handleKey(code: e.keyCode, flags: e.modifierFlags.intersection(.deviceIndependentFlagsMask), chars: e.charactersIgnoringModifiers ?? "")
    }

    func handleKey(code: UInt16, flags: NSEvent.ModifierFlags, chars: String) -> Bool {
        let cmd = flags.contains(.command)
        if model.page != nil {
            if code == 53 { model.page = nil; resize(); panel.makeFirstResponder(field); lastAction = "page-back"; return true }
            if cmd && code == 36, case .space(let u)? = model.page, let s = SpaceManager.shared.space(uuid: u) { jump(s); return true }
            let items = model.pageItems
            if !items.isEmpty {
                switch code {
                case 125: model.pageSelection = (model.pageSelection + 1) % items.count; return true
                case 126: model.pageSelection = (model.pageSelection - 1 + items.count) % items.count; return true
                case 36, 76: runPageItem(items[min(model.pageSelection, items.count - 1)]); return true
                default: break
                }
            }
            return false
        }
        switch code {
        case 53: // Esc
            lastAction = "esc"; close(restoreFocus: true); return true
        case 125: move(1); return true      // ↓
        case 126: move(-1); return true     // ↑
        case 36, 76: // Return / Enter
            if cmd {
                if let s = model.selectedSpace { openPage(s) }
            } else { activateSelection() }
            return true
        case 123 where cmd: switchTab(keepQuery: true); return true   // ⌘←
        case 124 where cmd: switchTab(keepQuery: true); return true   // ⌘→
        default: break
        }
        if cmd, let d = KeyCodes.digit(code) {
            if d == 1 { setTab(.spaces, keepQuery: false); return true }
            if d == 2 { setTab(.windows, keepQuery: false); return true }
        }
        if cmd && chars.lowercased() == "t" {
            let target = model.selectedSpace ?? SpaceManager.shared.currentSpace
            if let t = target { lastAction = "new-checklist"; close(restoreFocus: false); QuickSwitcher.onNewChecklist(t.uuid) }
            return true
        }
        if cmd && chars.lowercased() == "h" { lastAction = "toggle-notes"; QuickSwitcher.onToggleNotes(); return true }
        if !cmd && !flags.contains(.control) && !flags.contains(.option), model.tab == .spaces, model.query.isEmpty,
           let d = KeyCodes.digit(code), d >= 1, let s = SpaceManager.shared.space(globalIndex: d) {
            lastAction = "digit-\(d)"; jump(s); return true
        }
        return false
    }

    private func move(_ d: Int) {
        let n = model.rows.count
        guard n > 0 else { return }
        model.selection = (model.selection + d + n) % n
    }

    private func setTab(_ t: QSModel.Tab, keepQuery: Bool) {
        model.tab = t
        if !keepQuery { model.query = ""; field.stringValue = "" }
        model.selection = 0
        updatePlaceholder()
        resize()
        refocusField()
        lastAction = "tab-\(t.rawValue)"
    }

    /// Keep typing going into the search field (SwiftUI re-renders can steal first responder).
    private func refocusField() {
        panel.makeFirstResponder(field)
        if let ed = field.currentEditor() { ed.selectedRange = NSRange(location: field.stringValue.count, length: 0) }
    }

    private func switchTab(keepQuery: Bool) { setTab(model.tab == .spaces ? .windows : .spaces, keepQuery: keepQuery) }

    func activateSelection() {
        switch model.selectedRow {
        case .space(let s), .lastSpace(let s): jump(s)
        case .action(let a):
            if a.page != nil || a.items != nil { model.page = .action(a.id); model.pageSelection = 0; resize(); lastAction = "page-\(a.id)" }
            else { lastAction = "action-\(a.id)"; close(restoreFocus: true); a.run?() }
        case nil: NSSound.beep()
        }
    }

    func runPageItem(_ it: QSPageItem) {
        lastAction = "item-\(it.id)"
        if it.closes { close(restoreFocus: true) }
        it.run()
        if !it.closes { model.tick &+= 1 }
    }

    func openPage(_ s: LiveSpace) {
        model.page = .space(s.uuid)
        resize()
        lastAction = "space-page"
    }

    private func jump(_ s: LiveSpace) {
        lastAction = "jump-\(s.globalIndex)"
        close(restoreFocus: false)
        SpaceSwitcher.shared.go(to: s)
    }

    // MARK: CLI

    func state() -> [String: Any] {
        [
            "visible": isVisible, "isKey": panel?.isKeyWindow ?? false, "tab": model.tab.rawValue, "query": model.query,
            "selection": model.selection, "lastAction": lastAction,
            "page": model.page.map { p -> String in if case .space(let u) = p { return "space:\(u)" }; if case .action(let a) = p { return "action:\(a)" }; return "" } ?? "",
            "rows": model.rows.map { r -> String in
                switch r {
                case .lastSpace(let s): return "last:" + SpaceManager.shared.name(for: s)
                case .space(let s): return SpaceManager.shared.name(for: s)
                case .action(let a): return "action:" + a.title
                }
            },
            "frame": panel.map { ["x": $0.frame.minX, "y": $0.frame.minY, "w": $0.frame.width, "h": $0.frame.height] } ?? [:],
            "screen": panel?.screen?.displayUUID ?? "",
            "previousApp": previousApp?.bundleIdentifier ?? "",
            "pageItems": model.pageItems.map { ($0.section.isEmpty ? "" : $0.section + "/") + $0.title + ($0.checked ? " ✓" : "") },
            "pageSelection": model.pageSelection, "display": shownDisplay,
            "firstResponder": panel?.firstResponder.map { String(describing: type(of: $0)) } ?? "",
            "fieldText": field?.stringValue ?? "",
        ]
    }

    private func registerCommands() {
        let ipc = IPCServer.shared
        ipc.register("switcher open", help: "switcher open [windows]") { a in self.show(tab: a.first == "windows" ? .windows : .spaces); return self.state() }
        ipc.register("switcher close") { _ in self.close(restoreFocus: true); return self.state() }
        ipc.register("switcher state") { _ in self.state() }
        ipc.register("switcher type", help: "switcher type <text> — set search text") { a in
            self.field.stringValue = a.joined(separator: " "); self.controlTextDidChange(Notification(name: .init("x"))); return self.state()
        }
    }
}

// MARK: - SwiftUI content

struct QuickSwitcherView: View {
    @EnvironmentObject var model: QSModel
    @EnvironmentObject var app: AppModel

    var body: some View {
        let _ = (model.tick, app.tick)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                tabLabel("Spaces", "⌘1", .spaces)
                tabLabel("Windows", "⌘2", .windows)
                Spacer()
                Text(model.page != nil ? "↩ run · esc back" : model.tab == .windows ? "↩ run · esc close" : "↩ jump · ⌘↩ page · esc close").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).frame(height: 34)
            if let page = model.page {
                pageView(page)
            } else {
                list
            }
        }
    }

    func tabLabel(_ t: String, _ k: String, _ tab: QSModel.Tab) -> some View {
        HStack(spacing: 4) {
            Text(t).font(.system(size: 12, weight: model.tab == tab ? .semibold : .regular))
            Text(k).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(model.tab == tab ? Color.accentColor.opacity(0.25) : Color.clear))
    }

    var list: some View {
        let rows = model.rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        rowView(r, selected: i == model.selection)
                            .id(i)
                            .onTapGesture { model.selection = i; QuickSwitcher.shared.activateSelection() }
                    }
                    if rows.isEmpty {
                        Text(model.tab == .spaces ? "No matching Space" : "No window actions").foregroundStyle(.secondary).frame(height: 40)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .onChange(of: model.selection) { _, s in proxy.scrollTo(s) }
        }
    }

    @ViewBuilder
    func rowView(_ r: QSRow, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch r {
            case .space(let s), .lastSpace(let s):
                let sm = SpaceManager.shared
                let rec = sm.record(s.uuid)
                if case .lastSpace = r {
                    Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 22)
                } else {
                    SpaceBadge(number: s.globalIndex, colorHex: rec?.colorHex ?? "", size: 22)
                }
                SpaceIconView(icon: rec?.icon ?? .none, colorHex: rec?.colorHex ?? "", size: 15)
                VStack(alignment: .leading, spacing: 0) {
                    Text(sm.name(for: s)).font(.system(size: 15))
                    if case .lastSpace = r { Text("Last Space").font(.caption).foregroundStyle(.secondary) }
                }
                if s.isCurrent { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
                Spacer()
                if let hk = rec?.hotkey.flatMap(Hotkey.init) { Text(hk.display).font(.caption).foregroundStyle(.secondary) }
                if sm.displays.count > 1, let scr = sm.screen(forDisplay: s.displayUUID) {
                    Text(scr.displayName).font(.caption2).foregroundStyle(.tertiary)
                }
            case .action(let a):
                Image(systemName: a.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(a.tint).frame(width: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(a.title).font(.system(size: 15))
                    if !a.subtitle.isEmpty { Text(a.subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if a.page != nil || a.items != nil { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.3) : Color.clear))
        .contentShape(Rectangle())
    }

    func itemsPage(_ a: QSAction) -> some View {
        let items = model.pageItems
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: a.symbol).foregroundStyle(a.tint)
                    Text(a.title).font(.headline)
                }.padding(.horizontal, 10).padding(.bottom, 6)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    if !it.section.isEmpty && (i == 0 || items[i - 1].section != it.section) {
                        Text(it.section.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, 8)
                    }
                    HStack(spacing: 10) {
                        Image(systemName: it.symbol).foregroundStyle(it.tint).frame(width: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(it.title).font(.system(size: 14))
                            if !it.subtitle.isEmpty { Text(it.subtitle).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if it.checked { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 8).fill(i == model.pageSelection ? Color.accentColor.opacity(0.3) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { model.pageSelection = i; QuickSwitcher.shared.runPageItem(it) }
                }
            }.padding(12)
        }
    }

    @ViewBuilder
    func pageView(_ p: QSModel.Page) -> some View {
        switch p {
        case .space(let u):
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SpacePage(uuid: u)
                    HStack {
                        Spacer()
                        Button("Go to Space ⌘↩") {
                            if let s = SpaceManager.shared.space(uuid: u) { _ = QuickSwitcher.shared.handleKey(code: 36, flags: .command, chars: "\r"); _ = s }
                        }
                    }
                }.padding(16)
            }
        case .action(let id):
            if let a = QuickSwitcher.windowActions().first(where: { $0.id == id }) {
                if let v = a.page { v() } else if a.items != nil { itemsPage(a) } else { EmptyView() }
            }
        }
    }
}
