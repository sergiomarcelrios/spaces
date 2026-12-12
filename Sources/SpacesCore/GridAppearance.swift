import Foundation

/// How the window grid looks: presets or custom line width, color, number badges, cell padding.
public struct GridAppearance: Equatable, Sendable {
    public var lineWidth: Double
    public var colorHex: String
    public var showNumbers: Bool
    public var padding: Double

    public init(lineWidth: Double, colorHex: String, showNumbers: Bool, padding: Double) {
        self.lineWidth = lineWidth; self.colorHex = colorHex; self.showNumbers = showNumbers; self.padding = padding
    }

    public static let lineWidthRange: ClosedRange<Double> = 1...8
    public static let paddingRange: ClosedRange<Double> = 0...24

    public struct Preset: Sendable { public let id: String, name: String, value: GridAppearance }
    public static let presets: [Preset] = [
        Preset(id: "default", name: "Default", value: .init(lineWidth: 2, colorHex: "#5E81F4", showNumbers: true, padding: 6)),
        Preset(id: "subtle", name: "Subtle", value: .init(lineWidth: 1, colorHex: "#8E8E93", showNumbers: true, padding: 10)),
        Preset(id: "bold", name: "Bold", value: .init(lineWidth: 4, colorHex: "#FF9F0A", showNumbers: true, padding: 6)),
        Preset(id: "minimal", name: "Minimal", value: .init(lineWidth: 1, colorHex: "#FFFFFF", showNumbers: false, padding: 4)),
        Preset(id: "contrast", name: "High contrast", value: .init(lineWidth: 3, colorHex: "#FFD60A", showNumbers: true, padding: 8)),
    ]
    public static func preset(_ id: String) -> GridAppearance? { presets.first { $0.id == id }?.value }

    /// The preset these values equal, or "custom".
    public var presetID: String {
        Self.presets.first { $0.value == self.normalized }?.id ?? "custom"
    }

    /// Clamped to the allowed ranges, colour upper-cased with a leading #.
    public var normalized: GridAppearance {
        var c = colorHex.trimmingCharacters(in: .whitespaces).uppercased()
        if !c.hasPrefix("#") { c = "#" + c }
        return GridAppearance(lineWidth: min(max(lineWidth, Self.lineWidthRange.lowerBound), Self.lineWidthRange.upperBound),
                              colorHex: c, showNumbers: showNumbers,
                              padding: min(max(padding, Self.paddingRange.lowerBound), Self.paddingRange.upperBound))
    }
}

extension AppSettings {
    public var gridAppearance: GridAppearance {
        get { GridAppearance(lineWidth: gridLineWidth, colorHex: gridColorHex, showNumbers: gridShowNumbers, padding: gridPadding) }
        set {
            let n = newValue.normalized
            gridLineWidth = n.lineWidth; gridColorHex = n.colorHex; gridShowNumbers = n.showNumbers; gridPadding = n.padding
            gridPreset = n.presetID
        }
    }

    /// Apply a preset by id; false if unknown.
    @discardableResult
    public mutating func applyGridPreset(_ id: String) -> Bool {
        guard let p = GridAppearance.preset(id) else { return false }
        gridAppearance = p
        return true
    }
}
