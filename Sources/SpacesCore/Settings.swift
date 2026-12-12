import Foundation

extension KeyedDecodingContainer {
    public func get<T: Decodable>(_ key: Key, _ def: T) -> T { ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? def }
}

public enum MenuBarStyle: String, Codable, CaseIterable, Sendable { case icon, name, both }

/// App-wide settings (settings.json). Every field has a default so older files decode cleanly.
public struct AppSettings: Codable, Equatable, Sendable {
    // General
    public var menuBarStyle: MenuBarStyle = .both
    public var hoverStripEnabled: Bool = true
    public var missionControlLabels: Bool = true
    public var showFullscreenSpaces: Bool = true
    public var launchAtLogin: Bool = true
    // Switcher
    public var showLastSpaceRow: Bool = true
    public var doubleTapWindow: Double = 0.4
    public var switchMethod: String = "auto"        // auto | gesture | hotkey | arrows
    // Shortcuts: name → serialized Hotkey ("" = unset)
    public var shortcuts: [String: String] = [:]
    // Windows
    public var moveToSpaceModifier: String = "shift"
    public var moveToSpaceClickToPin: Bool = false
    public var dragTilingEnabled: Bool = true
    public var dragTilingModifier: String = "ctrl"
    public var gridLineWidth: Double = 2
    public var gridColorHex: String = "#5E81F4"
    public var gridShowNumbers: Bool = true
    public var gridPreset: String = "default"
    public var gridPadding: Double = 6
    public var pickWindows: Bool = false
    public var gridTourDone: Bool = false
    // Notes
    public var notesHidden: Bool = false
    // Time
    public var idleThresholdMinutes: Double = 5
    public var timeTrackingPaused: Bool = false
    // Onboarding
    public var onboardingDone: Bool = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case menuBarStyle, hoverStripEnabled, missionControlLabels, showFullscreenSpaces, launchAtLogin, showLastSpaceRow, doubleTapWindow, switchMethod,
             shortcuts, moveToSpaceModifier, moveToSpaceClickToPin, dragTilingEnabled, dragTilingModifier, gridLineWidth,
             gridColorHex, gridShowNumbers, gridPreset, gridPadding, pickWindows, gridTourDone, notesHidden,
             idleThresholdMinutes, timeTrackingPaused, onboardingDone
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        menuBarStyle = c.get(.menuBarStyle, d.menuBarStyle)
        hoverStripEnabled = c.get(.hoverStripEnabled, d.hoverStripEnabled)
        missionControlLabels = c.get(.missionControlLabels, d.missionControlLabels)
        showFullscreenSpaces = c.get(.showFullscreenSpaces, d.showFullscreenSpaces)
        launchAtLogin = c.get(.launchAtLogin, d.launchAtLogin)
        showLastSpaceRow = c.get(.showLastSpaceRow, d.showLastSpaceRow)
        doubleTapWindow = c.get(.doubleTapWindow, d.doubleTapWindow)
        switchMethod = c.get(.switchMethod, d.switchMethod)
        shortcuts = c.get(.shortcuts, d.shortcuts)
        moveToSpaceModifier = c.get(.moveToSpaceModifier, d.moveToSpaceModifier)
        moveToSpaceClickToPin = c.get(.moveToSpaceClickToPin, d.moveToSpaceClickToPin)
        dragTilingEnabled = c.get(.dragTilingEnabled, d.dragTilingEnabled)
        dragTilingModifier = c.get(.dragTilingModifier, d.dragTilingModifier)
        gridLineWidth = c.get(.gridLineWidth, d.gridLineWidth)
        gridColorHex = c.get(.gridColorHex, d.gridColorHex)
        gridShowNumbers = c.get(.gridShowNumbers, d.gridShowNumbers)
        gridPreset = c.get(.gridPreset, d.gridPreset)
        gridPadding = c.get(.gridPadding, d.gridPadding)
        pickWindows = c.get(.pickWindows, d.pickWindows)
        gridTourDone = c.get(.gridTourDone, d.gridTourDone)
        notesHidden = c.get(.notesHidden, d.notesHidden)
        idleThresholdMinutes = c.get(.idleThresholdMinutes, d.idleThresholdMinutes)
        timeTrackingPaused = c.get(.timeTrackingPaused, d.timeTrackingPaused)
        onboardingDone = c.get(.onboardingDone, d.onboardingDone)
    }
}
