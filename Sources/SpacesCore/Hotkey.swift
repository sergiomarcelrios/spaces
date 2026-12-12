import Foundation

/// A global keyboard shortcut: virtual key code + modifier set. Serialized as "cmd+shift+kc29" style strings:
/// modifiers joined by "+", final token "kc<code>". `display` renders ⌃⌥⇧⌘ + key glyph.
public struct Hotkey: Equatable, Hashable, Codable, Sendable {
    public struct Mods: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Mods(rawValue: 1 << 0)
        public static let option = Mods(rawValue: 1 << 1)
        public static let shift = Mods(rawValue: 1 << 2)
        public static let command = Mods(rawValue: 1 << 3)
        public static let function = Mods(rawValue: 1 << 4)
    }

    public var keyCode: UInt16
    public var mods: Mods

    public init(keyCode: UInt16, mods: Mods) { self.keyCode = keyCode; self.mods = mods }

    public var serialized: String {
        var parts: [String] = []
        if mods.contains(.control) { parts.append("ctrl") }
        if mods.contains(.option) { parts.append("alt") }
        if mods.contains(.shift) { parts.append("shift") }
        if mods.contains(.command) { parts.append("cmd") }
        if mods.contains(.function) { parts.append("fn") }
        parts.append("kc\(keyCode)")
        return parts.joined(separator: "+")
    }

    /// Accepts "cmd+kc29", "cmd+0", "ctrl+alt+n", "f3".
    public init?(_ s: String) {
        let parts = s.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.last, !last.isEmpty else { return nil }
        var m: Mods = []
        for p in parts.dropLast() {
            switch p {
            case "ctrl", "control", "⌃": m.insert(.control)
            case "alt", "opt", "option", "⌥": m.insert(.option)
            case "shift", "⇧": m.insert(.shift)
            case "cmd", "command", "⌘": m.insert(.command)
            case "fn": m.insert(.function)
            default: return nil
            }
        }
        if last.hasPrefix("kc"), let c = UInt16(last.dropFirst(2)) {
            keyCode = c
        } else if let c = KeyCodes.code(for: last) {
            keyCode = c
        } else { return nil }
        mods = m
    }

    public var display: String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + KeyCodes.glyph(keyCode)
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let h = Hotkey(s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad hotkey \(s)")) }
        self = h
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(serialized) }
}

/// US-layout virtual key codes (Carbon kVK_*).
public enum KeyCodes {
    public static let table: [(String, UInt16, String)] = [
        ("a", 0, "A"), ("s", 1, "S"), ("d", 2, "D"), ("f", 3, "F"), ("h", 4, "H"), ("g", 5, "G"), ("z", 6, "Z"), ("x", 7, "X"),
        ("c", 8, "C"), ("v", 9, "V"), ("b", 11, "B"), ("q", 12, "Q"), ("w", 13, "W"), ("e", 14, "E"), ("r", 15, "R"),
        ("y", 16, "Y"), ("t", 17, "T"), ("1", 18, "1"), ("2", 19, "2"), ("3", 20, "3"), ("4", 21, "4"), ("6", 22, "6"),
        ("5", 23, "5"), ("=", 24, "="), ("9", 25, "9"), ("7", 26, "7"), ("-", 27, "-"), ("8", 28, "8"), ("0", 29, "0"),
        ("]", 30, "]"), ("o", 31, "O"), ("u", 32, "U"), ("[", 33, "["), ("i", 34, "I"), ("p", 35, "P"), ("return", 36, "↩"),
        ("l", 37, "L"), ("j", 38, "J"), ("'", 39, "'"), ("k", 40, "K"), (";", 41, ";"), ("\\", 42, "\\"), (",", 43, ","),
        ("/", 44, "/"), ("n", 45, "N"), ("m", 46, "M"), (".", 47, "."), ("tab", 48, "⇥"), ("space", 49, "Space"),
        ("`", 50, "`"), ("delete", 51, "⌫"), ("escape", 53, "⎋"), ("esc", 53, "⎋"),
        ("f1", 122, "F1"), ("f2", 120, "F2"), ("f3", 99, "F3"), ("f4", 118, "F4"), ("f5", 96, "F5"), ("f6", 97, "F6"),
        ("f7", 98, "F7"), ("f8", 100, "F8"), ("f9", 101, "F9"), ("f10", 109, "F10"), ("f11", 103, "F11"), ("f12", 111, "F12"),
        ("left", 123, "←"), ("right", 124, "→"), ("down", 125, "↓"), ("up", 126, "↑"),
        ("home", 115, "↖"), ("end", 119, "↘"), ("pageup", 116, "⇞"), ("pagedown", 121, "⇟"), ("forwarddelete", 117, "⌦"),
    ]
    public static func code(for name: String) -> UInt16? { table.first { $0.0 == name }?.1 }
    public static func glyph(_ code: UInt16) -> String { table.first { $0.1 == code }?.2 ?? "kc\(code)" }
    public static func name(_ code: UInt16) -> String? { table.first { $0.1 == code }?.0 }
    /// Number row key code → digit (1–9, 0)
    public static func digit(_ code: UInt16) -> Int? {
        switch code { case 18: return 1; case 19: return 2; case 20: return 3; case 21: return 4; case 23: return 5
        case 22: return 6; case 26: return 7; case 28: return 8; case 25: return 9; case 29: return 0; default: return nil }
    }
}

/// Named global shortcut actions with defaults.
public enum ShortcutName: String, CaseIterable, Sendable {
    case quickSwitcher, jumpBack, openGrid, smartArrange, arrangeCurrentWindow, openNotes, dockNote
    case leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, center, maximize, repeatLast, nextDisplay, previousDisplay

    public var title: String {
        switch self {
        case .quickSwitcher: return "Quick Switcher"; case .jumpBack: return "Jump back"; case .openGrid: return "Open grid"
        case .smartArrange: return "Smart arrange"; case .arrangeCurrentWindow: return "Arrange current window"
        case .openNotes: return "Open notes for this Space"; case .dockNote: return "Dock / undock note"
        case .leftHalf: return "Left half"; case .rightHalf: return "Right half"; case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"; case .topLeft: return "Top left"; case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"; case .bottomRight: return "Bottom right"; case .firstThird: return "First third"
        case .centerThird: return "Center third"; case .lastThird: return "Last third"; case .center: return "Center"
        case .maximize: return "Maximize"; case .repeatLast: return "Repeat last placement"
        case .nextDisplay: return "Move to next display"; case .previousDisplay: return "Move to previous display"
        }
    }

    public var defaultHotkey: String {
        switch self {
        case .quickSwitcher: return "cmd+0"
        case .jumpBack: return "ctrl+alt+b"   // onboarding lets the user change it
        case .openGrid: return "ctrl+alt+g"
        case .smartArrange: return "ctrl+alt+a"
        case .arrangeCurrentWindow: return "ctrl+alt+shift+a"
        case .openNotes: return "ctrl+alt+n"
        case .dockNote: return "cmd+shift+w"     // only while a note is key (local)
        case .leftHalf: return "ctrl+alt+left"; case .rightHalf: return "ctrl+alt+right"
        case .topHalf: return "ctrl+alt+up"; case .bottomHalf: return "ctrl+alt+down"
        case .topLeft: return "ctrl+alt+u"; case .topRight: return "ctrl+alt+i"
        case .bottomLeft: return "ctrl+alt+j"; case .bottomRight: return "ctrl+alt+k"
        case .firstThird: return "ctrl+alt+d"; case .centerThird: return "ctrl+alt+f"; case .lastThird: return "ctrl+alt+e"
        case .center: return "ctrl+alt+c"; case .maximize: return "ctrl+alt+return"
        case .repeatLast: return "ctrl+alt+r"
        case .nextDisplay: return "ctrl+alt+cmd+right"; case .previousDisplay: return "ctrl+alt+cmd+left"
        }
    }
}
