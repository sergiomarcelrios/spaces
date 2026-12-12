import Foundation

/// First-run flow: welcome → Accessibility → mru-spaces → Quick Switcher shortcut → Jump-back shortcut
/// (try it) → optional grid tour → done.
public enum OnboardingStep: String, CaseIterable, Sendable {
    case welcome, accessibility, mru, quickSwitcher, jumpBack, gridTour, done

    public var title: String {
        switch self {
        case .welcome: return "Welcome to Spaces"
        case .accessibility: return "Allow Accessibility"
        case .mru: return "Keep your Spaces in order"
        case .quickSwitcher: return "Quick Switcher shortcut"
        case .jumpBack: return "Jump back"
        case .gridTour: return "Window grid"
        case .done: return "You're set"
        }
    }
    public var next: OnboardingStep? { Self.allCases.firstIndex(of: self).flatMap { Self.allCases[safeIndex: $0 + 1] } }
    public var back: OnboardingStep? { Self.allCases.firstIndex(of: self).flatMap { Self.allCases[safeIndex: $0 - 1] } }
    public var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    /// Whether Continue is allowed: nothing blocks except the steps that need the system state fixed.
    /// Accessibility and mru can still be skipped (logged), so the user is never stuck.
    public func blocking(accessibility: Bool, mruOn: Bool) -> Bool {
        switch self {
        case .accessibility: return !accessibility
        case .mru: return mruOn
        default: return false
        }
    }
}

extension Array {
    subscript(safeIndex i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
