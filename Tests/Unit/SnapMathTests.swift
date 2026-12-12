import Testing
import CoreGraphics
@testable import SpacesCore

@Suite struct SnapMathTests {
    let vf = CGRect(x: 0, y: 25, width: 2560, height: 1415)

    @Test func halvesCycle() {
        #expect(SnapMath.rect(.leftHalf, step: 0, in: vf) == CGRect(x: 0, y: 25, width: 1280, height: 1415))
        #expect(SnapMath.rect(.leftHalf, step: 1, in: vf).width == 1706)
        #expect(SnapMath.rect(.leftHalf, step: 2, in: vf).width == 853)
        #expect(SnapMath.rect(.leftHalf, step: 3, in: vf).width == 1280)
        let r = SnapMath.rect(.rightHalf, step: 1, in: vf)
        #expect(abs(r.maxX - vf.maxX) <= 1 && r.width == 1706)
        let b = SnapMath.rect(.bottomHalf, step: 0, in: vf)
        #expect(abs(b.maxY - vf.maxY) <= 1 && b.height == 707)
    }

    @Test func quartersAndMaximize() {
        #expect(SnapMath.rect(.bottomRight, in: vf) == CGRect(x: 1280, y: 732, width: 1280, height: 707))
        #expect(SnapMath.rect(.maximize, step: 5, in: vf) == vf)
    }

    @Test func thirdsWalkAndRotateOnPortrait() {
        #expect(SnapMath.rect(.firstThird, step: 0, in: vf).minX == 0)
        #expect(SnapMath.rect(.firstThird, step: 1, in: vf).minX == 853)
        #expect(SnapMath.rect(.lastThird, step: 0, in: vf).minX == 1706)
        let portrait = CGRect(x: 2560, y: 0, width: 1080, height: 1920)
        let t = SnapMath.rect(.centerThird, in: portrait)
        #expect(t.width == 1080 && t.minY == 640 && t.height == 640)
    }

    @Test func centerCyclesHalfThenFull() {
        let c0 = SnapMath.rect(.center, step: 0, in: vf)
        #expect(c0.width == 1280 && c0.minX == 640 && c0.height == vf.height)
        #expect(SnapMath.rect(.center, step: 1, in: vf) == vf)
    }

    @Test func repeatDetection() {
        let r = SnapMath.rect(.leftHalf, in: vf)
        #expect(SnapMath.nextStep(previous: (.leftHalf, 0, r), action: .leftHalf, current: r.insetBy(dx: 5, dy: 5)) == 1)
        #expect(SnapMath.nextStep(previous: (.leftHalf, 2, r), action: .leftHalf, current: r) == 0)
        #expect(SnapMath.nextStep(previous: (.leftHalf, 0, r), action: .rightHalf, current: r) == 0)
        // moved by the user since → start over
        #expect(SnapMath.nextStep(previous: (.leftHalf, 0, r), action: .leftHalf, current: r.offsetBy(dx: 200, dy: 0)) == 0)
    }

    @Test func translateKeepsRelativePlacement() {
        let a = CGRect(x: 0, y: 25, width: 2560, height: 1415), b = CGRect(x: -2560, y: 25, width: 2560, height: 1415)
        let r = CGRect(x: 1280, y: 25, width: 1280, height: 1415)
        #expect(SnapMath.translate(r, from: a, to: b) == CGRect(x: -1280, y: 25, width: 1280, height: 1415))
        let big = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        let t = SnapMath.translate(big, from: a, to: b)
        #expect(b.contains(t) || t == b)
    }

    @Test func anchorKeepsEdges() {
        let target = SnapMath.rect(.rightHalf, in: vf)
        let p = SnapMath.anchor(actual: CGSize(width: 1270, height: 1400), target: target, in: vf)
        #expect(p.x == vf.maxX - 1270)
        let left = SnapMath.rect(.leftHalf, in: vf)
        #expect(SnapMath.anchor(actual: CGSize(width: 1270, height: 1400), target: left, in: vf).x == 0)
    }

    @Test func dragZones() {
        func z(_ fx: CGFloat, _ fy: CGFloat) -> SnapAction {
            SnapMath.dragZone(CGPoint(x: vf.minX + vf.width * fx, y: vf.minY + vf.height * fy), in: vf)
        }
        #expect(z(0.02, 0.02) == .topLeft && z(0.98, 0.98) == .bottomRight)
        #expect(z(0.05, 0.5) == .leftHalf && z(0.95, 0.5) == .rightHalf)
        #expect(z(0.5, 0.05) == .maximize && z(0.5, 0.5) == .center)
        #expect(z(0.2, 0.95) == .firstThird && z(0.5, 0.95) == .centerThird && z(0.8, 0.95) == .lastThird)
    }
}
