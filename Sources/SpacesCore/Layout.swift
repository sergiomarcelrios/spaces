import CoreGraphics
import Foundation

/// SpaceSpaceLayout = grid tree (recursive splits with ratios) + optional app per cell + the Spaces that use it.
public enum Axis: String, Codable, Sendable {
    case columns   // children side by side (vertical dividers)
    case rows      // children stacked (horizontal dividers)
    public var other: Axis { self == .columns ? .rows : .columns }
}

public struct Cell: Codable, Equatable, Sendable {
    public var id: String
    public var app: String?          // bundle id that always goes into this cell
    public init(id: String = SpaceLayout.newID(), app: String? = nil) { self.id = id; self.app = app }
}

public indirect enum LayoutNode: Equatable, Sendable {
    case leaf(Cell)
    case split(Axis, [Double], [LayoutNode])   // ratios sum to 1, one per child
}

extension LayoutNode: Codable {
    enum K: String, CodingKey { case cell, axis, ratios, children }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        if let cell = try c.decodeIfPresent(Cell.self, forKey: .cell) { self = .leaf(cell); return }
        let kids = try c.decode([LayoutNode].self, forKey: .children)
        var r = try c.decodeIfPresent([Double].self, forKey: .ratios) ?? []
        if r.count != kids.count { r = Array(repeating: 1 / Double(max(kids.count, 1)), count: kids.count) }
        self = .split(try c.decode(Axis.self, forKey: .axis), r, kids)
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        switch self {
        case .leaf(let cell): try c.encode(cell, forKey: .cell)
        case .split(let a, let r, let k): try c.encode(a, forKey: .axis); try c.encode(r, forKey: .ratios); try c.encode(k, forKey: .children)
        }
    }
}

public struct SpaceLayout: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var root: LayoutNode
    public var builtIn: Bool
    public init(id: String = SpaceLayout.newID(), name: String, root: LayoutNode, builtIn: Bool = false) {
        self.id = id; self.name = name; self.root = root; self.builtIn = builtIn
    }
    public static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    // MARK: built-ins
    static func even(_ axis: Axis, _ n: Int, _ prefix: String) -> LayoutNode {
        .split(axis, Array(repeating: 1 / Double(n), count: n), (1...n).map { .leaf(Cell(id: "\(prefix)\($0)")) })
    }
    public static let builtIns: [SpaceLayout] = [
        SpaceLayout(id: "two-columns", name: "Two columns", root: even(.columns, 2, "c"), builtIn: true),
        SpaceLayout(id: "two-rows", name: "Two rows", root: even(.rows, 2, "r"), builtIn: true),
        SpaceLayout(id: "four-quarters", name: "Four quarters",
               root: .split(.rows, [0.5, 0.5], [even(.columns, 2, "t"), even(.columns, 2, "b")]), builtIn: true),
        SpaceLayout(id: "three-columns", name: "Three columns", root: even(.columns, 3, "c"), builtIn: true),
        SpaceLayout(id: "six", name: "Six",
               root: .split(.rows, [0.5, 0.5], [even(.columns, 3, "t"), even(.columns, 3, "b")]), builtIn: true),
        SpaceLayout(id: "nine", name: "Nine",
               root: even3x3(), builtIn: true),
    ]
    static func even3x3() -> LayoutNode {
        .split(.rows, Array(repeating: 1.0 / 3, count: 3), ["t", "m", "b"].map { even(.columns, 3, $0) })
    }
}

/// A cell placed on screen: 1-based number in reading order of the tree.
public struct PlacedCell: Equatable, Sendable {
    public let id: String
    public let number: Int
    public let rect: CGRect
    public let app: String?
}

/// A draggable divider between children `index` and `index+1` of the split at `path`.
public struct LayoutDivider: Equatable, Sendable {
    public let path: [Int]
    public let index: Int
    public let axis: Axis
    public let rect: CGRect      // thin hit rect along the divider
    public let span: CGRect      // the split's frame (for ratio math)
}

public enum LayoutMath {
    public static let minRatio = 0.08

    /// Cells laid out in `frame` (top-left coords), `gap` px between neighbours.
    public static func cells(_ node: LayoutNode, in frame: CGRect, gap: CGFloat = 0) -> [PlacedCell] {
        var out: [PlacedCell] = []
        walk(node, frame, gap) { cell, r in out.append(PlacedCell(id: cell.id, number: out.count + 1, rect: r, app: cell.app)) }
        return out
    }

    static func walk(_ n: LayoutNode, _ f: CGRect, _ gap: CGFloat, _ visit: (Cell, CGRect) -> Void) {
        switch n {
        case .leaf(let c): visit(c, f.integral)
        case .split(let a, let r, let kids):
            for (i, k) in kids.enumerated() { walk(k, childFrame(a, r, i, f, gap), gap, visit) }
        }
    }

    static func childFrame(_ a: Axis, _ r: [Double], _ i: Int, _ f: CGRect, _ gap: CGFloat) -> CGRect {
        let n = CGFloat(r.count)
        let avail = (a == .columns ? f.width : f.height) - gap * (n - 1)
        let start = r[..<i].reduce(0, +)
        let off = CGFloat(start) * avail + gap * CGFloat(i)
        let len = CGFloat(r[i]) * avail
        return a == .columns ? CGRect(x: f.minX + off, y: f.minY, width: len, height: f.height)
                             : CGRect(x: f.minX, y: f.minY + off, width: f.width, height: len)
    }

    public static func dividers(_ node: LayoutNode, in frame: CGRect, gap: CGFloat = 0, hit: CGFloat = 8) -> [LayoutDivider] {
        var out: [LayoutDivider] = []
        func go(_ n: LayoutNode, _ f: CGRect, _ path: [Int]) {
            guard case .split(let a, let r, let kids) = n else { return }
            for i in 0..<kids.count {
                let cf = childFrame(a, r, i, f, gap)
                if i < kids.count - 1 {
                    let rect = a == .columns
                        ? CGRect(x: cf.maxX + gap / 2 - hit / 2, y: f.minY, width: hit, height: f.height)
                        : CGRect(x: f.minX, y: cf.maxY + gap / 2 - hit / 2, width: f.width, height: hit)
                    out.append(LayoutDivider(path: path, index: i, axis: a, rect: rect, span: f))
                }
                go(kids[i], cf, path + [i])
            }
        }
        go(node, frame, [])
        return out
    }

    // MARK: edits

    /// Split a cell in two along `axis` (columns = side by side). Returns the new cell's id.
    @discardableResult
    public static func split(_ node: inout LayoutNode, cell id: String, axis: Axis) -> String? {
        let new = Cell()
        var done = false
        func go(_ n: LayoutNode) -> LayoutNode {
            switch n {
            case .leaf(let c) where c.id == id:
                done = true
                return .split(axis, [0.5, 0.5], [.leaf(c), .leaf(new)])
            case .leaf: return n
            case .split(let a, let r, let kids):
                // same-axis parent: insert as a sibling (halving the cell's share) instead of nesting
                if a == axis, let i = kids.firstIndex(where: { if case .leaf(let c) = $0 { return c.id == id }; return false }) {
                    done = true
                    var r2 = r, k2 = kids
                    let half = r[i] / 2
                    r2[i] = half; r2.insert(half, at: i + 1); k2.insert(.leaf(new), at: i + 1)
                    return .split(a, r2, k2)
                }
                return .split(a, r, kids.map(go))
            }
        }
        node = go(node)
        return done ? new.id : nil
    }

    /// Remove a cell; its share goes to its neighbours; single-child splits collapse. The last cell can't be removed.
    @discardableResult
    public static func remove(_ node: inout LayoutNode, cell id: String) -> Bool {
        guard count(node) > 1 else { return false }
        var done = false
        func go(_ n: LayoutNode) -> LayoutNode? {
            switch n {
            case .leaf(let c): if c.id == id { done = true; return nil }; return n
            case .split(let a, let r, let kids):
                var r2: [Double] = [], k2: [LayoutNode] = []
                for (i, k) in kids.enumerated() { if let x = go(k) { r2.append(r[i]); k2.append(x) } }
                if k2.isEmpty { return nil }
                if k2.count == 1 { return k2[0] }
                let s = r2.reduce(0, +)
                return .split(a, r2.map { $0 / s }, k2)
            }
        }
        if let n = go(node) { node = n }
        return done
    }

    /// Move divider `index` of the split at `path` so it sits at fraction `f` (0…1) of that split's extent.
    public static func setDivider(_ node: inout LayoutNode, path: [Int], index: Int, fraction f: Double) {
        func go(_ n: LayoutNode, _ p: ArraySlice<Int>) -> LayoutNode {
            guard case .split(let a, var r, var kids) = n else { return n }
            if let first = p.first {
                kids[first] = go(kids[first], p.dropFirst())
                return .split(a, r, kids)
            }
            guard index >= 0, index < r.count - 1 else { return n }
            let before = r[..<index].reduce(0, +), pair = r[index] + r[index + 1]
            let lo = before + minRatio, hi = before + pair - minRatio
            let x = min(max(f, lo), hi)
            r[index] = x - before; r[index + 1] = pair - r[index]
            return .split(a, r, kids)
        }
        node = go(node, path[...])
    }

    public static func setApp(_ node: inout LayoutNode, cell id: String, app: String?) {
        func go(_ n: LayoutNode) -> LayoutNode {
            switch n {
            case .leaf(var c): if c.id == id { c.app = app }; return .leaf(c)
            case .split(let a, let r, let kids): return .split(a, r, kids.map(go))
            }
        }
        node = go(node)
    }

    public static func count(_ n: LayoutNode) -> Int {
        if case .split(_, _, let k) = n { return k.map(count).reduce(0, +) }
        return 1
    }

    /// Default split direction for a click: across the longer side (wide cell → side by side).
    public static func naturalAxis(for r: CGRect) -> Axis { r.width >= r.height ? .columns : .rows }

    /// Gives every cell a fresh id (used when copying a layout).
    public static func reID(_ n: LayoutNode) -> LayoutNode {
        switch n {
        case .leaf(let c): return .leaf(Cell(app: c.app))
        case .split(let a, let r, let k): return .split(a, r, k.map(reID))
        }
    }
}
