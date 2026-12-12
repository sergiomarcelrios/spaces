import Foundation
import CoreGraphics

/// A note that lives on one Space. Frames are Cocoa screen coordinates.
public struct Note: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, checklist }
    public enum Edge: String, Codable, Sendable { case left, right }
    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var text: String
        public var done: Bool
        public init(id: String = Note.newID(), text: String, done: Bool = false) { self.id = id; self.text = text; self.done = done }
    }

    public var id: String
    public var spaceUUID: String
    public var kind: Kind
    public var text: String
    public var items: [Item]
    public var frame: CGRect?
    public var dockEdge: Edge?
    public var undockedFrame: CGRect?
    /// Closed with × — reopened by ⌃⌥N (open this Space's notes).
    public var closed: Bool = false
    public var created: Date

    public var docked: Bool { dockEdge != nil }

    public init(id: String = Note.newID(), spaceUUID: String, kind: Kind, text: String = "", items: [Item] = [], frame: CGRect? = nil, created: Date = Date()) {
        self.id = id; self.spaceUUID = spaceUUID; self.kind = kind; self.text = text
        self.items = kind == .checklist && items.isEmpty ? [Item(text: "")] : items
        self.frame = frame; self.created = created
    }

    public static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    /// First non-empty line (text) or first item (checklist), else the kind name.
    public var title: String {
        let src = kind == .text ? text.split(separator: "\n").map(String.init) : items.map(\.text)
        if let t = src.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) { return t }
        return kind == .text ? "Note" : "Checklist"
    }

    public var progress: (done: Int, total: Int) {
        let real = items.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        return (real.filter(\.done).count, real.count)
    }

    /// Text ↔ checklist: lines become items ("- [x] " / "- [ ] " / "- " prefixes understood) and back.
    public mutating func convert(to k: Kind) {
        guard k != kind else { return }
        if k == .checklist {
            items = text.split(separator: "\n", omittingEmptySubsequences: true).map { raw -> Item in
                var s = String(raw).trimmingCharacters(in: .whitespaces)
                var done = false
                for (p, d) in [("- [x] ", true), ("- [X] ", true), ("- [ ] ", false), ("- ", false), ("• ", false)] where s.hasPrefix(p) {
                    s = String(s.dropFirst(p.count)); done = d; break
                }
                return Item(text: s, done: done)
            }
            if items.isEmpty { items = [Item(text: "")] }
            text = ""
        } else {
            text = items.filter { !$0.text.isEmpty }.map { ($0.done ? "- [x] " : "- [ ] ") + $0.text }.joined(separator: "\n")
            items = []
        }
        kind = k
    }

    // custom decoding so older/partial files load
    enum CodingKeys: String, CodingKey { case id, spaceUUID, kind, text, items, frame, dockEdge, undockedFrame, closed, created }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        spaceUUID = try c.decode(String.self, forKey: .spaceUUID)
        kind = c.get(.kind, Kind.text)
        text = c.get(.text, "")
        items = c.get(.items, [Item]())
        frame = c.get(.frame, CGRect?.none)
        dockEdge = c.get(.dockEdge, Edge?.none)
        undockedFrame = c.get(.undockedFrame, CGRect?.none)
        closed = c.get(.closed, false)
        created = c.get(.created, Date(timeIntervalSince1970: 0))
    }
}

/// Note window geometry (Cocoa coordinates, `vf` = the screen's visible frame).
public enum NoteGeometry {
    public static let defaultSize = CGSize(width: 280, height: 300)
    public static let minSize = CGSize(width: 180, height: 120)
    public static let dockWidth: CGFloat = 230
    public static let dockMaxHeight: CGFloat = 320
    public static let margin: CGFloat = 20

    /// New note: top-right of the screen, cascading down-left per existing note.
    public static func newFrame(index: Int, in vf: CGRect) -> CGRect {
        let off = CGFloat(index % 8) * 28
        let r = CGRect(x: vf.maxX - defaultSize.width - margin - off, y: vf.maxY - defaultSize.height - margin - off,
                       width: defaultSize.width, height: defaultSize.height)
        return clamp(r, in: vf)
    }

    /// Keep a frame fully on the screen (shrinking if bigger than the screen).
    public static func clamp(_ r: CGRect, in vf: CGRect) -> CGRect {
        let w = min(max(r.width, minSize.width), vf.width), h = min(max(r.height, minSize.height), vf.height)
        let x = min(max(r.minX, vf.minX), vf.maxX - w), y = min(max(r.minY, vf.minY), vf.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Docked: compact, flush against the nearer side edge, same vertical position (clamped).
    public static func dock(_ r: CGRect, in vf: CGRect) -> (frame: CGRect, edge: Note.Edge) {
        let edge: Note.Edge = r.midX < vf.midX ? .left : .right
        let h = min(r.height, dockMaxHeight)
        let x = edge == .left ? vf.minX : vf.maxX - dockWidth
        let top = min(r.maxY, vf.maxY)
        let f = CGRect(x: x, y: max(vf.minY, top - h), width: dockWidth, height: h)
        return (f, edge)
    }

    /// Same relative position on another screen (move to display).
    public static func move(_ r: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
        let fx = a.width > r.width ? (r.minX - a.minX) / (a.width - r.width) : 0
        let fy = a.height > r.height ? (r.minY - a.minY) / (a.height - r.height) : 0
        let w = min(r.width, b.width), h = min(r.height, b.height)
        return clamp(CGRect(x: b.minX + max(0, min(1, fx)) * (b.width - w), y: b.minY + max(0, min(1, fy)) * (b.height - h), width: w, height: h), in: b)
    }
}
