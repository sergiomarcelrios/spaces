import Testing
import Foundation
import CoreGraphics
@testable import SpacesCore

@Suite struct LayoutTests {
    let f = CGRect(x: 0, y: 0, width: 1200, height: 800)

    @Test func builtInsHaveExpectedCells() {
        let n = SpaceLayout.builtIns.map { LayoutMath.count($0.root) }
        #expect(n == [2, 2, 4, 3, 6, 9])
        #expect(SpaceLayout.builtIns.map(\.name) == ["Two columns", "Two rows", "Four quarters", "Three columns", "Six", "Nine"])
        let nine = LayoutMath.cells(SpaceLayout.builtIns[5].root, in: CGRect(x: 0, y: 0, width: 1200, height: 900))
        #expect(nine[4].rect == CGRect(x: 400, y: 300, width: 400, height: 300))
        let q = LayoutMath.cells(SpaceLayout.builtIns[2].root, in: f)
        #expect(q.map(\.number) == [1, 2, 3, 4])
        #expect(q[3].rect == CGRect(x: 600, y: 400, width: 600, height: 400))
    }

    @Test func gapsBetweenCells() {
        let c = LayoutMath.cells(SpaceLayout.builtIns[0].root, in: f, gap: 10)
        #expect(c[0].rect == CGRect(x: 0, y: 0, width: 595, height: 800))
        #expect(c[1].rect.minX == 605 && c[1].rect.maxX == 1200)
    }

    @Test func splitNestsOrInsertsSibling() {
        var n = SpaceLayout.builtIns[0].root
        let id = LayoutMath.split(&n, cell: "c1", axis: .rows)!
        var c = LayoutMath.cells(n, in: f)
        #expect(c.count == 3 && c[1].id == id && c[1].rect == CGRect(x: 0, y: 400, width: 600, height: 400))
        // same axis as parent → sibling, not a nested split
        LayoutMath.split(&n, cell: "c2", axis: .columns)
        guard case .split(.columns, let r, let k) = n else { Issue.record("root changed"); return }
        #expect(k.count == 3 && r == [0.5, 0.25, 0.25])
        c = LayoutMath.cells(n, in: f)
        #expect(c.count == 4 && c.last!.rect.minX == 900)
    }

    @Test func removeRedistributesAndCollapses() {
        var n = SpaceLayout.builtIns[3].root
        #expect(LayoutMath.remove(&n, cell: "c2"))
        let c = LayoutMath.cells(n, in: f)
        #expect(c.count == 2 && c[0].rect.width == 600)
        var q = SpaceLayout.builtIns[2].root
        LayoutMath.remove(&q, cell: "t1")
        let qc = LayoutMath.cells(q, in: f)
        #expect(qc.count == 3 && qc[0].rect == CGRect(x: 0, y: 0, width: 1200, height: 400))
        var one = LayoutNode.leaf(Cell(id: "x"))
        #expect(!LayoutMath.remove(&one, cell: "x"))
    }

    @Test func dividersAndRatioDrag() {
        var n = SpaceLayout.builtIns[2].root
        let d = LayoutMath.dividers(n, in: f)
        #expect(d.count == 3)
        let mid = d.first { $0.path.isEmpty }!
        #expect(mid.axis == .rows && mid.rect.midY == 400)
        LayoutMath.setDivider(&n, path: [], index: 0, fraction: 0.25)
        #expect(LayoutMath.cells(n, in: f)[0].rect.height == 200)
        LayoutMath.setDivider(&n, path: [1], index: 0, fraction: 0.99)    // clamped
        let c = LayoutMath.cells(n, in: f)
        #expect(c[3].rect.width >= 1200 * LayoutMath.minRatio - 1)
    }

    @Test func appsAndCodableRoundTrip() throws {
        var l = SpaceLayout.builtIns[0]
        LayoutMath.setApp(&l.root, cell: "c2", app: "com.apple.Safari")
        let data = try JSONEncoder().encode(l)
        let back = try JSONDecoder().decode(SpaceLayout.self, from: data)
        #expect(back == l)
        #expect(LayoutMath.cells(back.root, in: f)[1].app == "com.apple.Safari")
    }

    @Test func naturalAxis() {
        #expect(LayoutMath.naturalAxis(for: CGRect(x: 0, y: 0, width: 600, height: 400)) == .columns)
        #expect(LayoutMath.naturalAxis(for: CGRect(x: 0, y: 0, width: 300, height: 800)) == .rows)
    }
}
