import Testing
import Foundation
@testable import SpacesCore

@Suite struct AutomationTests {
    @Test func groupOrderAndEnabled() {
        var g = AutomationGroup(spaceUUID: "S", name: "Work", trigger: .enter, actions: [
            .init(id: "a", kind: .launchApp, value: "com.apple.Safari"),
            .init(id: "b", kind: .runScript, value: "echo hi", enabled: false),
            .init(id: "c", kind: .openFolder, value: "/tmp"),
        ])
        #expect(g.runnable.map(\.id) == ["a", "c"])
        let m1 = g.move("c", by: -1); #expect(m1 && g.actions.map(\.id) == ["a", "c", "b"])
        let m2 = g.move("a", by: -1); #expect(!m2)
        let m3 = g.move("a", by: 1); #expect(m3 && g.actions.map(\.id) == ["c", "a", "b"])
    }

    @Test func codable() throws {
        let g = AutomationGroup(spaceUUID: "S", name: "Morning", details: "start the day", trigger: .click,
                                actions: [.init(kind: .runShortcut, value: "Focus", timeout: 10)])
        #expect(try JSONDecoder().decode(AutomationGroup.self, from: JSONEncoder().encode(g)) == g)
        let old = try JSONDecoder().decode(AutomationGroup.self, from: Data(#"{"id":"x","spaceUUID":"S","actions":[{"id":"1","kind":"runScript"}]}"#.utf8))
        #expect(old.trigger == .click && old.enabled && old.actions[0].timeout == 30 && old.actions[0].enabled)
    }

    @Test func summaries() {
        #expect(AutomationAction(kind: .launchApp, value: "/Applications/Safari.app").summary == "Launch App · Safari")
        #expect(AutomationAction(kind: .launchApp, value: "com.apple.TextEdit").summary == "Launch App · com.apple.TextEdit")
        #expect(AutomationAction(kind: .runScript, value: "echo 1\necho 2").summary == "Run Script · echo 1")
        #expect(AutomationAction(kind: .openFolder, value: NSHomeDirectory() + "/Desktop").summary == "Open Folder · ~/Desktop")
    }

    @Test func settlerIgnoresSwipeThrough() {
        var s = SpaceSettler()
        s.seed(display: "D", space: "A")
        #expect(s.settle(display: "D", current: "A") == nil)            // A → B → A within the debounce
        let r = s.settle(display: "D", current: "C")                     // A → B → C: only A exit, C enter
        #expect(r?.exit == "A" && r?.enter == "C")
        #expect(s.settle(display: "D", current: "C") == nil)
        let first = s.settle(display: "E", current: "X")                 // unseen display: enter only
        #expect(first?.exit == nil && first?.enter == "X")
    }
}
