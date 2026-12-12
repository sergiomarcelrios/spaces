import Testing
@testable import SpacesCore

@Suite struct FuzzySearchTests {
    @Test func emptyQueryMatchesAll() { #expect(FuzzySearch.score("", "Mail") == 0) }
    @Test func subsequenceRequired() {
        #expect(FuzzySearch.score("ml", "Mail") != nil)
        #expect(FuzzySearch.score("xyz", "Mail") == nil)
        #expect(FuzzySearch.score("lm", "Mail") == nil)
    }
    @Test func caseInsensitive() { #expect(FuzzySearch.score("MAIL", "mail") != nil) }
    @Test func exactBeatsPrefixBeatsSubstringBeatsScattered() {
        let exact = FuzzySearch.score("code", "Code")!
        let prefix = FuzzySearch.score("code", "Code Review")!
        let sub = FuzzySearch.score("code", "My Code")!
        let scattered = FuzzySearch.score("code", "Chrome Desktop")!
        #expect(exact > prefix && prefix > sub && sub > scattered)
    }
    @Test func wordStartsPreferred() {
        #expect(FuzzySearch.score("dw", "Design Work")! > FuzzySearch.score("dw", "Sandwich")!)
    }
    @Test func filterOrdersAndKeepsStableTies() {
        let items = ["Personal", "Mail", "Music", "Mail Archive"]
        #expect(FuzzySearch.filter(items, query: "mail") { $0 } == ["Mail", "Mail Archive"])
        #expect(FuzzySearch.filter(items, query: "") { $0 } == items)
        #expect(FuzzySearch.filter(items, query: "m") { $0 }.first == "Mail")
    }
}

@Suite struct HotkeyTests {
    @Test func parseNamesAndCodes() {
        #expect(Hotkey("cmd+0") == Hotkey(keyCode: 29, mods: [.command]))
        #expect(Hotkey("ctrl+alt+n") == Hotkey(keyCode: 45, mods: [.control, .option]))
        #expect(Hotkey("shift+cmd+kc13") == Hotkey(keyCode: 13, mods: [.shift, .command]))
        #expect(Hotkey("f3")?.keyCode == 99)
        #expect(Hotkey("bogus+x") == nil)
        #expect(Hotkey("") == nil)
    }
    @Test func roundTrip() {
        for s in ShortcutName.allCases.map(\.defaultHotkey) {
            let h = Hotkey(s)!
            #expect(Hotkey(h.serialized) == h)
        }
    }
    @Test func display() {
        #expect(Hotkey("ctrl+alt+shift+cmd+left")!.display == "⌃⌥⇧⌘←")
        #expect(Hotkey("cmd+0")!.display == "⌘0")
    }
    @Test func defaultsHaveNoConflicts() {
        let all = ShortcutName.allCases.filter { $0 != .dockNote }.map { Hotkey($0.defaultHotkey)! }
        #expect(Set(all).count == all.count)
    }
    @Test func digits() {
        #expect((18...29).compactMap { KeyCodes.digit(UInt16($0)) }.sorted() == [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
    }
}
