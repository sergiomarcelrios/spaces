import AppKit
import SpacesCore

/// Menu bar title (current Space icon + name, tinted) and the dropdown's Spaces section.
enum StatusMenu {
    /// Hooks other phases fill in.
    static var onSelectSpace: (LiveSpace) -> Void = { _ in }
    static var spaceRowExtras: [(LiveSpace, NSMenu) -> Void] = []   // items appended to each Space's submenu
    static var actionSections: [(NSMenu) -> Void] = []               // Quick Switcher, grid, … (in order)
    private static var mruCache: (Date, Bool)?

    static func install() {
        let sb = StatusBarController.shared
        sb.titleProvider = { title() }
        sb.menuBuilders = [buildSpaces, { m in actionSections.forEach { $0(m) } }, buildFooter]
        NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) { _ in sb.refresh() }
    }

    static func title() -> (title: NSAttributedString, image: NSImage?) {
        // Name text is always white (legible on dark menu bars); the Space color lives on the icon,
        // or on a small dot before the name when there is no tinted image (emoji / no icon).
        let font = NSFont.menuBarFont(ofSize: 0)
        let white: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let sm = SpaceManager.shared
        guard let s = sm.currentSpace else { return (NSAttributedString(string: "Spaces", attributes: white), nil) }
        let rec = sm.record(s.uuid)
        let color = SpaceVisuals.color(rec)
        let style = Settings.current.menuBarStyle
        let name = sm.name(for: s)
        let t = NSMutableAttributedString()
        var image: NSImage?
        let icon = rec?.icon ?? .none
        if style != .name {
            switch icon {
            case .emoji(let e): t.append(NSAttributedString(string: e + (style == .both ? " " : ""), attributes: [.font: font]))
            case .symbol: image = SpaceVisuals.symbolImage(icon, color: color)
            case .none: if style == .icon { image = SpaceVisuals.badge("\(s.globalIndex)", color: color) }
            }
        }
        if style != .icon || (icon == .none && image == nil) {
            if style == .both && image == nil {
                t.append(NSAttributedString(string: "\u{25CF} ", attributes: [.font: NSFont.menuBarFont(ofSize: font.pointSize * 0.7),
                                                                              .foregroundColor: color,
                                                                              .baselineOffset: 1.5]))
            }
            t.append(NSAttributedString(string: name, attributes: white))
        }
        return (t, image)
    }

    static func rowTitle(_ s: LiveSpace) -> NSAttributedString {
        let sm = SpaceManager.shared
        let rec = sm.record(s.uuid)
        let t = NSMutableAttributedString()
        if case .emoji(let e) = rec?.icon ?? .none { t.append(NSAttributedString(string: e + "  ")) }
        t.append(NSAttributedString(string: sm.name(for: s), attributes: [.font: NSFont.menuFont(ofSize: 0)]))
        return t
    }

    static func buildSpaces(_ menu: NSMenu) {
        let sm = SpaceManager.shared
        sm.refresh()
        let multi = sm.displays.count > 1
        for (di, d) in sm.displays.enumerated() {
            if multi {
                let screenName = sm.screen(forDisplay: d.uuid)?.displayName ?? "Display \(di + 1)"
                let h = NSMenuItem(title: screenName, action: nil, keyEquivalent: "")
                h.isEnabled = false
                menu.addItem(h)
            }
            for s in d.spaces where !s.isFullscreen || Settings.current.showFullscreenSpaces {
                let rec = sm.record(s.uuid)
                let mi = ClosureMenuItem(title: "") { onSelectSpace(s) }
                mi.attributedTitle = rowTitle(s)
                mi.state = s.isCurrent ? .on : .off
                let color = SpaceVisuals.color(rec)
                mi.image = SpaceVisuals.symbolImage(rec?.icon ?? .none, color: color)
                    ?? SpaceVisuals.badge(s.isFullscreen ? "F" : "\(s.globalIndex)", color: color)
                if s.globalIndex >= 1 && s.globalIndex <= 9 && !s.isFullscreen {
                    mi.keyEquivalent = "\(s.globalIndex)"; mi.keyEquivalentModifierMask = []
                }
                mi.identifier = NSUserInterfaceItemIdentifier("space-\(s.uuid)")
                let sub = NSMenu()
                for extra in spaceRowExtras { extra(s, sub) }
                StatusBarController.shared.addItem(sub, "Edit Space…", mods: []) { SettingsWindow.show(tab: .spaces, space: s.uuid) }
                mi.submenu = sub
                // Clicking a row with a submenu doesn't fire its action in NSMenu → add an explicit jump item first.
                let jump = ClosureMenuItem(title: "Go to \(sm.name(for: s))") { onSelectSpace(s) }
                sub.insertItem(jump, at: 0)
                sub.insertItem(.separator(), at: 1)
                menu.addItem(mi)
            }
        }
        menu.addItem(.separator())
    }

    static func buildFooter(_ menu: NSMenu) {
        let sb = StatusBarController.shared
        // mru-spaces warning (cached 10 s — it shells out)
        let now = Date()
        if mruCache == nil || now.timeIntervalSince(mruCache!.0) > 10 { mruCache = (now, SystemChecks.mruSpacesEnabled) }
        if mruCache!.1 {
            sb.addItem(menu, "⚠︎ Turn off “Rearrange Spaces by recent use”…", mods: []) {
                SystemChecks.disableMRUSpaces(); mruCache = nil
            }
        }
        if !menu.items.isEmpty, menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        sb.addItem(menu, "Settings…", key: ",") { SettingsWindow.show() }
        sb.addItem(menu, "Check for Updates…", mods: []) {
            let a = NSAlert(); a.messageText = "Spaces \(AppDelegate.version)"; a.informativeText = "Personal build — updates come from the source repo."
            NSApp.activate(ignoringOtherApps: true); a.runModal()
        }
        sb.addItem(menu, "Quit Spaces", key: "q") { NSApp.terminate(nil) }
    }
}
