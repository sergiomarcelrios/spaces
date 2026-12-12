import Testing
import Foundation
@testable import SpacesCore

@Suite struct Phase11Tests {
    @Test func presetsRoundTrip() {
        var s = AppSettings()
        #expect(s.gridAppearance.presetID == "default")
        for p in GridAppearance.presets {
            let ok = s.applyGridPreset(p.id); #expect(ok)
            #expect(s.gridPreset == p.id && s.gridAppearance == p.value)
        }
        let bad = s.applyGridPreset("nope"); #expect(!bad)
    }

    @Test func customAndClamping() {
        var s = AppSettings()
        s.applyGridPreset("bold")
        var a = s.gridAppearance; a.lineWidth = 5; s.gridAppearance = a
        #expect(s.gridPreset == "custom" && s.gridLineWidth == 5)
        a.lineWidth = 40; a.padding = -3; a.colorHex = "ff9f0a"; s.gridAppearance = a
        #expect(s.gridLineWidth == 8 && s.gridPadding == 0 && s.gridColorHex == "#FF9F0A")
        // matching values become the preset again
        s.gridAppearance = GridAppearance(lineWidth: 4, colorHex: "#ff9f0a", showNumbers: true, padding: 6)
        #expect(s.gridPreset == "bold")
    }

    @Test func onboardingFlow() {
        #expect(OnboardingStep.welcome.next == .accessibility)
        #expect(OnboardingStep.allCases.map(\.rawValue) == ["welcome", "accessibility", "mru", "quickSwitcher", "jumpBack", "gridTour", "done"])
        #expect(OnboardingStep.done.next == nil && OnboardingStep.welcome.back == nil)
        #expect(OnboardingStep.jumpBack.number == 5)
        #expect(OnboardingStep.accessibility.blocking(accessibility: false, mruOn: false))
        #expect(!OnboardingStep.accessibility.blocking(accessibility: true, mruOn: true))
        #expect(OnboardingStep.mru.blocking(accessibility: true, mruOn: true))
        #expect(!OnboardingStep.quickSwitcher.blocking(accessibility: false, mruOn: true))
    }
}
