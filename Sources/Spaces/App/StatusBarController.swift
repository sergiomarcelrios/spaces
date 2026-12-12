import AppKit

/// Owns the NSStatusItem. Title/menu content is provided by `StatusMenuBuilder` (extended per phase).
final class StatusBarController: NSObject, NSMenuDelegate {
    static let shared = StatusBarController()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()

    /// Builders append menu sections; called each time the menu opens.
    var menuBuilders: [(NSMenu) -> Void] = []
    /// Produces the attributed title for the button.
    var titleProvider: () -> (title: NSAttributedString, image: NSImage?) = {
        (NSAttributedString(string: "Spaces"), nil)
    }

    func install() {
        item.autosaveName = "SpacesMain"
        item.behavior = []
        item.isVisible = true
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        refresh()
    }

    func refresh() {
        guard let button = item.button else { return }
        let t = titleProvider()
        button.attributedTitle = t.title
        button.image = t.image
        button.imagePosition = t.image == nil ? .noImage : (t.title.length == 0 ? .imageOnly : .imageLeading)
        button.setAccessibilityLabel("Spaces: " + t.title.string)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for b in menuBuilders { b(menu) }
        if menu.items.isEmpty { menu.addItem(withTitle: "Spaces", action: nil, keyEquivalent: "") }
    }

    /// Frame of the status item window in Cocoa screen coordinates (nil if not on screen).
    var buttonFrame: CGRect? {
        guard let w = item.button?.window else { return nil }
        return w.frame
    }
    var windowNumber: Int { item.button?.window?.windowNumber ?? -1 }

    func addItem(_ menu: NSMenu, _ title: String, key: String = "", mods: NSEvent.ModifierFlags = [.command], action: @escaping () -> Void) {
        let mi = ClosureMenuItem(title: title, keyEquivalent: key, action: action)
        mi.keyEquivalentModifierMask = mods
        menu.addItem(mi)
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let closure: () -> Void
    init(title: String, keyEquivalent: String = "", action: @escaping () -> Void) {
        closure = action
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { closure() }
}
