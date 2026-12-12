import Testing
@testable import SpacesCore

@Suite struct SmartArrangeTests {
    // big left column (1) + two small right cells (2, 3)
    let slots = [SmartArrange.Slot(id: "a", number: 1, area: 50, app: nil),
                 SmartArrange.Slot(id: "b", number: 2, area: 25, app: nil),
                 SmartArrange.Slot(id: "c", number: 3, area: 25, app: nil)]
    func w(_ id: UInt32, _ b: String, _ r: Int) -> SmartArrange.Win { .init(id: id, bundle: b, rank: r) }

    @Test func frontmostGetsBiggestCell() {
        let r = SmartArrange.arrange(slots: slots, windows: [w(1, "x", 2), w(2, "y", 0), w(3, "z", 1)], learned: [:], layoutID: "L")
        #expect(r.placement == [2: "a", 3: "b", 1: "c"])
        #expect(r.cycleLength == 3 && r.stacked.isEmpty)
    }

    @Test func assignedAppWins() {
        var s = slots; s[2] = .init(id: "c", number: 3, area: 25, app: "mail")
        let r = SmartArrange.arrange(slots: s, windows: [w(1, "x", 0), w(2, "mail", 1)], learned: [:], layoutID: "L")
        #expect(r.placement[2] == "c" && r.placement[1] == "a" && r.fixed == [2])
    }

    @Test func learnedPreferenceBeatsRecency() {
        let learned: SmartArrange.Learned = ["y": [SmartArrange.key("L", "c"): 3], "x": [SmartArrange.key("L", "a"): 1]]
        let r = SmartArrange.arrange(slots: slots, windows: [w(1, "y", 0), w(2, "x", 1), w(3, "z", 2)], learned: learned, layoutID: "L")
        #expect(r.placement == [1: "c", 2: "a", 3: "b"])
        // learning is per layout
        let other = SmartArrange.arrange(slots: slots, windows: [w(1, "y", 0), w(2, "x", 1), w(3, "z", 2)], learned: learned, layoutID: "M")
        #expect(other.placement[1] == "a")
    }

    @Test func pressAgainCyclesDeterministically() {
        let ws = [w(1, "x", 0), w(2, "y", 1), w(3, "z", 2)]
        let r0 = SmartArrange.arrange(slots: slots, windows: ws, learned: [:], layoutID: "L", cycle: 0)
        let r1 = SmartArrange.arrange(slots: slots, windows: ws, learned: [:], layoutID: "L", cycle: 1)
        let r3 = SmartArrange.arrange(slots: slots, windows: ws, learned: [:], layoutID: "L", cycle: 3)
        #expect(r0.placement != r1.placement)
        #expect(r3.placement == r0.placement)
        #expect(Set(r1.placement.values) == ["a", "b", "c"])
        // assigned apps never move when cycling
        var s = slots; s[0] = .init(id: "a", number: 1, area: 50, app: "x")
        for k in 0..<4 { #expect(SmartArrange.arrange(slots: s, windows: ws, learned: [:], layoutID: "L", cycle: k).placement[1] == "a") }
    }

    @Test func extraWindowsStack() {
        let ws = (0..<5).map { w(UInt32($0 + 1), "app\($0)", $0) }
        let r = SmartArrange.arrange(slots: slots, windows: ws, learned: [:], layoutID: "L")
        #expect(r.placement.count == 5 && r.stacked == [4, 5])
        #expect(r.placement[4] == "a" && r.placement[5] == "b")
    }

    @Test func bestSlotForCurrentWindow() {
        let x = w(9, "x", 0)
        #expect(SmartArrange.bestSlot(for: x, slots: slots, occupied: ["a"], learned: [:], layoutID: "L") == "b")
        #expect(SmartArrange.bestSlot(for: x, slots: slots, occupied: [], learned: ["x": [SmartArrange.key("L", "c"): 2]], layoutID: "L") == "c")
        var s = slots; s[1] = .init(id: "b", number: 2, area: 25, app: "x")
        #expect(SmartArrange.bestSlot(for: x, slots: s, occupied: [], learned: [:], layoutID: "L") == "b")
    }
}
