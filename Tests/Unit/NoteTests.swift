import Testing
import Foundation
import CoreGraphics
@testable import SpacesCore

@Suite struct NoteTests {
    let vf = CGRect(x: 0, y: 0, width: 2560, height: 1410)

    @Test func titlesAndProgress() {
        var n = Note(spaceUUID: "S", kind: .text, text: "\n  Groceries \nmilk")
        #expect(n.title == "Groceries")
        n.text = ""
        #expect(n.title == "Note")
        let c = Note(spaceUUID: "S", kind: .checklist, items: [.init(text: "a", done: true), .init(text: "b"), .init(text: " ")])
        #expect(c.title == "a")
        #expect(c.progress == (1, 2))
        #expect(Note(spaceUUID: "S", kind: .checklist).items.count == 1)   // starts with one empty row
    }

    @Test func convertRoundTrip() {
        var n = Note(spaceUUID: "S", kind: .text, text: "- [x] done thing\n- [ ] todo\nplain")
        n.convert(to: .checklist)
        #expect(n.kind == .checklist && n.text.isEmpty)
        #expect(n.items.map(\.text) == ["done thing", "todo", "plain"])
        #expect(n.items.map(\.done) == [true, false, false])
        n.convert(to: .text)
        #expect(n.text == "- [x] done thing\n- [ ] todo\n- [ ] plain" && n.items.isEmpty)
    }

    @Test func codableAndLenientDecoding() throws {
        var n = Note(spaceUUID: "S", kind: .checklist, items: [.init(text: "x")], frame: CGRect(x: 1, y: 2, width: 3, height: 4))
        n.dockEdge = .left
        let back = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(n))
        #expect(back == n)
        let old = try JSONDecoder().decode(Note.self, from: Data(#"{"id":"a","spaceUUID":"S"}"#.utf8))
        #expect(old.kind == .text && old.frame == nil && !old.docked)
    }

    @Test func geometry() {
        let f0 = NoteGeometry.newFrame(index: 0, in: vf), f1 = NoteGeometry.newFrame(index: 1, in: vf)
        #expect(f0.maxX == vf.maxX - 20 && f0.maxY == vf.maxY - 20)
        #expect(f1.minX == f0.minX - 28 && f1.minY == f0.minY - 28)
        #expect(NoteGeometry.clamp(CGRect(x: -500, y: 5000, width: 300, height: 300), in: vf) == CGRect(x: 0, y: 1110, width: 300, height: 300))
        let (d, e) = NoteGeometry.dock(CGRect(x: 2000, y: 600, width: 300, height: 500), in: vf)
        #expect(e == .right && d.maxX == vf.maxX && d.width == NoteGeometry.dockWidth && d.height == NoteGeometry.dockMaxHeight && d.maxY == 1100)
        #expect(NoteGeometry.dock(CGRect(x: 100, y: 600, width: 300, height: 200), in: vf).edge == .left)
        let other = CGRect(x: 2560, y: 0, width: 1080, height: 1890)
        let m = NoteGeometry.move(CGRect(x: 2560 - 300, y: 0, width: 300, height: 300), from: vf, to: other)
        #expect(m.maxX == other.maxX && m.minY == other.minY && other.contains(m))
    }
}
