import Foundation

/// One step of an automation group.
public struct AutomationAction: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case launchApp, openFolder, runShortcut, runScript
        public var label: String {
            switch self { case .launchApp: "Launch App"; case .openFolder: "Open Folder"; case .runShortcut: "Run Shortcut"; case .runScript: "Run Script" }
        }
        public var symbol: String {
            switch self { case .launchApp: "app.badge"; case .openFolder: "folder"; case .runShortcut: "square.stack.3d.up"; case .runScript: "terminal" }
        }
    }
    public var id: String
    public var kind: Kind
    /// bundle id or .app path / folder path / shortcut name / zsh script
    public var value: String
    public var enabled: Bool
    /// seconds (scripts and shortcuts)
    public var timeout: Double

    public init(id: String = Note.newID(), kind: Kind, value: String, enabled: Bool = true, timeout: Double = 30) {
        self.id = id; self.kind = kind; self.value = value; self.enabled = enabled; self.timeout = timeout
    }

    enum CodingKeys: String, CodingKey { case id, kind, value, enabled, timeout }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        value = c.get(.value, "")
        enabled = c.get(.enabled, true)
        timeout = c.get(.timeout, 30.0)
    }

    /// Short line for lists: "Launch App · Safari".
    public var summary: String {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown: String
        switch kind {
        case .launchApp:
            let last = v.contains("/") ? (v as NSString).lastPathComponent : v
            shown = last.hasSuffix(".app") ? String(last.dropLast(4)) : last
        case .openFolder: shown = (v as NSString).abbreviatingWithTildeInPath
        case .runScript: shown = v.split(separator: "\n").first.map(String.init) ?? ""
        case .runShortcut: shown = v
        }
        return "\(kind.label) · \(shown)"
    }
}

/// Named group of actions with one trigger, owned by a Space.
public struct AutomationGroup: Codable, Equatable, Identifiable, Sendable {
    public enum Trigger: String, Codable, CaseIterable, Sendable {
        case enter, exit, click
        public var label: String { switch self { case .enter: "On Enter"; case .exit: "On Exit"; case .click: "On Click" } }
    }
    public var id: String
    public var spaceUUID: String
    public var name: String
    public var details: String
    public var trigger: Trigger
    public var enabled: Bool
    public var actions: [AutomationAction]

    public init(id: String = Note.newID(), spaceUUID: String, name: String, details: String = "", trigger: Trigger, enabled: Bool = true, actions: [AutomationAction] = []) {
        self.id = id; self.spaceUUID = spaceUUID; self.name = name; self.details = details; self.trigger = trigger; self.enabled = enabled; self.actions = actions
    }

    enum CodingKeys: String, CodingKey { case id, spaceUUID, name, details, trigger, enabled, actions }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceUUID = try c.decode(String.self, forKey: .spaceUUID)
        name = c.get(.name, "Group")
        details = c.get(.details, "")
        trigger = c.get(.trigger, Trigger.click)
        enabled = c.get(.enabled, true)
        actions = c.get(.actions, [AutomationAction]())
    }

    /// Enabled actions in execution order.
    public var runnable: [AutomationAction] { actions.filter(\.enabled) }

    /// Move an action one step up (-1) or down (+1); false if it can't move.
    @discardableResult
    public mutating func move(_ actionID: String, by d: Int) -> Bool {
        guard let i = actions.firstIndex(where: { $0.id == actionID }), actions.indices.contains(i + d) else { return false }
        actions.swapAt(i, i + d); return true
    }
}

/// Swipe-through filter for Space triggers: a change only counts once the display has *stayed* on a
/// Space for the debounce interval; then it is reported against the last settled Space on that display.
public struct SpaceSettler: Sendable {
    public private(set) var settled: [String: String] = [:]     // display → Space uuid
    public init() {}

    /// Seed without firing (launch).
    public mutating func seed(display: String, space: String) { settled[display] = space }

    /// Call when the debounce timer fires with the Space the display is on now.
    /// Returns the Space exited and entered, or nil if nothing changed (swiped through and back).
    public mutating func settle(display: String, current: String) -> (exit: String?, enter: String)? {
        let prev = settled[display]
        guard prev != current else { return nil }
        settled[display] = current
        return (prev, current)
    }
}
