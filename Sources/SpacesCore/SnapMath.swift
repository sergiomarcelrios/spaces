import CoreGraphics

/// Rectangle-parity snap geometry. Pure functions over top-left-origin rects (AX / CG coordinates).
/// Behaviour follows Rectangle (rxhanson, MIT): halves cycle ½ → ⅔ → ⅓ on repeat, thirds walk first → center → last,
/// center cycles half → full, quarters/maximize don't cycle.
public enum SnapAction: String, CaseIterable, Codable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird
    case center, maximize

    /// Number of distinct placements reached by pressing the shortcut repeatedly.
    public var cycleLength: Int {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: return 3
        case .firstThird, .centerThird, .lastThird: return 3
        case .center: return 2
        default: return 1
        }
    }
}

public enum SnapMath {
    static let halfCycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]

    /// Target rect for `action` on a display whose visible frame is `vf`, `step` = 0-based repeat count.
    public static func rect(_ action: SnapAction, step: Int = 0, in vf: CGRect) -> CGRect {
        let s = step % action.cycleLength
        let w = vf.width, h = vf.height
        func r(_ x: CGFloat, _ y: CGFloat, _ ww: CGFloat, _ hh: CGFloat) -> CGRect {
            CGRect(x: (vf.minX + x).rounded(.down), y: (vf.minY + y).rounded(.down), width: ww.rounded(.down), height: hh.rounded(.down))
        }
        switch action {
        case .leftHalf: let f = halfCycle[s]; return r(0, 0, w * f, h)
        case .rightHalf: let f = halfCycle[s]; return r(w * (1 - f), 0, w * f, h)
        case .topHalf: let f = halfCycle[s]; return r(0, 0, w, h * f)
        case .bottomHalf: let f = halfCycle[s]; return r(0, h * (1 - f), w, h * f)
        case .topLeft: return r(0, 0, w / 2, h / 2)
        case .topRight: return r(w / 2, 0, w / 2, h / 2)
        case .bottomLeft: return r(0, h / 2, w / 2, h / 2)
        case .bottomRight: return r(w / 2, h / 2, w / 2, h / 2)
        case .firstThird: return third([0, 1, 2][s], vf, landscape: w >= h)
        case .centerThird: return third([1, 0, 2][s], vf, landscape: w >= h)
        case .lastThird: return third([2, 1, 0][s], vf, landscape: w >= h)
        case .center: return s == 0 ? r(w / 4, 0, w / 2, h) : r(0, 0, w, h)
        case .maximize: return r(0, 0, w, h)
        }
    }

    /// Thirds are columns on landscape displays and rows on portrait ones (Rectangle behaviour).
    static func third(_ i: Int, _ vf: CGRect, landscape: Bool) -> CGRect {
        if landscape {
            let w = vf.width / 3
            return CGRect(x: (vf.minX + w * CGFloat(i)).rounded(.down), y: vf.minY, width: w.rounded(.down), height: vf.height)
        }
        let h = vf.height / 3
        return CGRect(x: vf.minX, y: (vf.minY + h * CGFloat(i)).rounded(.down), width: vf.width, height: h.rounded(.down))
    }

    /// Repeat detection: same action again and the window still sits where we put it (apps may round sizes).
    public static func nextStep(previous: (action: SnapAction, step: Int, rect: CGRect)?, action: SnapAction, current: CGRect) -> Int {
        guard let p = previous, p.action == action, close(p.rect, current, tolerance: 30) else { return 0 }
        return (p.step + 1) % action.cycleLength
    }

    public static func close(_ a: CGRect, _ b: CGRect, tolerance t: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= t && abs(a.minY - b.minY) <= t && abs(a.width - b.width) <= t && abs(a.height - b.height) <= t
    }

    /// Same relative placement on another display (move to next/previous display).
    public static func translate(_ r: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
        let fx = (r.minX - a.minX) / a.width, fy = (r.minY - a.minY) / a.height
        let fw = min(r.width / a.width, 1), fh = min(r.height / a.height, 1)
        var out = CGRect(x: b.minX + fx * b.width, y: b.minY + fy * b.height, width: fw * b.width, height: fh * b.height)
        out.origin.x = min(max(out.minX, b.minX), b.maxX - out.width)
        out.origin.y = min(max(out.minY, b.minY), b.maxY - out.height)
        return out.integral
    }

    /// After an app clamps the size (min size / resize increments), keep the window glued to the edges it was snapped to.
    public static func anchor(actual: CGSize, target: CGRect, in vf: CGRect) -> CGPoint {
        var x = target.minX, y = target.minY
        if abs(target.maxX - vf.maxX) < 2 && abs(target.minX - vf.minX) >= 2 { x = target.maxX - actual.width }
        else if abs(target.minX - vf.minX) >= 2 && abs(target.maxX - vf.maxX) >= 2 { x = target.midX - actual.width / 2 }
        if abs(target.maxY - vf.maxY) < 2 && abs(target.minY - vf.minY) >= 2 { y = target.maxY - actual.height }
        else if abs(target.minY - vf.minY) >= 2 && abs(target.maxY - vf.maxY) >= 2 { y = target.midY - actual.height / 2 }
        x = min(max(x, vf.minX), max(vf.minX, vf.maxX - actual.width))
        y = min(max(y, vf.minY), max(vf.minY, vf.maxY - actual.height))
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Drag-tiling zone under the pointer (modifier held): corners → quarters, left/right bands → halves,
    /// top band → maximize, bottom band → thirds, interior → center.
    public static func dragZone(_ p: CGPoint, in vf: CGRect, band: CGFloat = 0.15) -> SnapAction {
        let fx = (p.x - vf.minX) / vf.width, fy = (p.y - vf.minY) / vf.height
        let left = fx < band, right = fx > 1 - band, top = fy < band, bottom = fy > 1 - band
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .leftHalf
        case (_, true, _, _): return .rightHalf
        case (_, _, true, _): return .maximize
        case (_, _, _, true): return fx < 1.0 / 3 ? .firstThird : (fx < 2.0 / 3 ? .centerThird : .lastThird)
        default: return .center
        }
    }
}
