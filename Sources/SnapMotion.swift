import CoreGraphics
import Foundation

enum SnapMotion: String, CaseIterable {
    case softClose = "Soft Close"
    case magneticCatch = "Magnetic Catch"
    case cushionedSpring = "Cushioned Spring"
    case arc = "Arc"
    case tuckAndExpand = "Tuck and Expand"
    case pullback = "Pullback"
    case genie = "Genie-style"
    case drawer = "Drawer Soft Close"

    var duration: TimeInterval {
        switch self {
        case .softClose: 0.300
        case .magneticCatch: 0.320
        case .cushionedSpring: 0.420
        case .arc: 0.400
        case .tuckAndExpand: 0.440
        case .pullback: 0.375
        case .genie: 0.680
        case .drawer: 2.572
        }
    }

    static func speed(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(1.5, max(0.5, (value * 20).rounded() / 20))
    }

    func duration(speed: Double, slow: Bool) -> TimeInterval {
        duration / Self.speed(speed) * (slow ? 3 : 1)
    }

    func frame(at fraction: Double, from start: CGRect, to end: CGRect, within usable: CGRect) -> CGRect {
        if fraction <= 0 { return start }
        if fraction >= 1 { return end }
        let t = CGFloat(fraction)
        var travel = Self.easeOut(t)
        var resize = travel
        var down: CGFloat = 0
        var squeeze: CGFloat = 0
        var shorten: CGFloat = 0
        var edgeAnchored = false
        var seat: CGFloat = 0

        switch self {
        case .softClose:
            break
        case .magneticCatch:
            travel = Self.easeOut(Self.unit(t / 0.76))
            resize = Self.smooth(Self.unit((t - 0.30) / 0.70))
        case .cushionedSpring:
            let arrive: CGFloat = 0.55
            let recoil = Self.unit((t - arrive) / (1 - arrive))
            resize = Self.easeOut(Self.unit(t / arrive))
            travel = t < arrive ? resize : 1 - 0.095 * sin(.pi * recoil) * (1 - 0.38 * recoil)
        case .arc:
            travel = Self.smooth(t)
            resize = Self.smooth(Self.unit((t - 0.25) / 0.75))
            down = usable.height * 0.14 * Self.swell(t)
        case .tuckAndExpand:
            travel = Self.smooth(t)
            resize = Self.smooth(Self.unit((t - 0.23) / 0.77))
            squeeze = min(start.width, end.width) * 0.28 * Self.swell(t)
        case .pullback:
            let turn: CGFloat = 0.24
            let advance = Self.unit((t - turn) / (1 - turn))
            travel = t < turn ? -0.16 * Self.smooth(t / turn) : -0.16 + 1.16 * Self.easeOut(Self.smooth(advance))
            resize = Self.smooth(advance)
        case .genie:
            let narrowing = Self.swell(Self.unit(t / 0.86))
            travel = Self.easeOut(Self.unit(t / 0.68))
            resize = Self.smooth(Self.unit((t - 0.28) / 0.72))
            squeeze = min(start.width, end.width) * 0.35 * narrowing
            shorten = min(start.height, end.height) * 0.31 * narrowing
            edgeAnchored = true
        case .drawer:
            let ms = t * 2572
            travel = Self.drawerProgress(ms)
            resize = travel
            if ms > 2112 {
                let settle = Self.unit((ms - 2112) / 460)
                let ease = (CGFloat(0), CGFloat(0), CGFloat(0.58), CGFloat(1))
                seat = 2.5 * (settle < 0.30
                    ? Self.bezier(settle / 0.30, ease)
                    : 1 - Self.bezier((settle - 0.30) / 0.70, ease))
            }
        }

        let width = Self.mix(start.width, end.width, by: resize) - squeeze
        let height = Self.mix(start.height, end.height, by: resize) - shorten - seat
        let x = Self.mix(start.minX, end.minX, by: travel)
            + (edgeAnchored ? (end.midX < usable.midX ? squeeze : 0) : squeeze / 2)
        let y = Self.mix(start.minY, end.minY, by: resize) + down + shorten / 2 + seat
        // A window that began across displays can keep its starting footprint.
        // Extra movement stays inside the selected display and that footprint.
        let bounds = usable.union(start)
        return CGRect(x: min(bounds.maxX - width, max(bounds.minX, x)),
                      y: min(bounds.maxY - height, max(bounds.minY, y)),
                      width: width, height: height)
    }

    private static func drawerProgress(_ ms: CGFloat) -> CGFloat {
        // The task board's close curve, with the last segment retimed to 820 ms.
        if ms <= 646 { return 0.76 * bezier(ms / 646, (0.55, 0, 0.90, 0.55)) }
        if ms <= 1292 { return 0.76 + 0.09 * bezier((ms - 646) / 646, (0.10, 0.75, 0.30, 1)) }
        return 0.85 + 0.15 * bezier((ms - 1292) / 820, (0.50, 0, 0.30, 1))
    }

    private static func bezier(_ t: CGFloat, _ points: (CGFloat, CGFloat, CGFloat, CGFloat)) -> CGFloat {
        guard t > 0 && t < 1 else { return unit(t) }
        func coordinate(_ u: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let v = 1 - u
            return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
        }
        let (x1, y1, x2, y2) = points
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<17 {
            let mid = (low + high) / 2
            if coordinate(mid, x1, x2) < t {
                low = mid
            } else {
                high = mid
            }
        }
        return coordinate((low + high) / 2, y1, y2)
    }

    private static func mix(_ start: CGFloat, _ end: CGFloat, by t: CGFloat) -> CGFloat { start + (end - start) * t }
    private static func unit(_ t: CGFloat) -> CGFloat { min(1, max(0, t)) }
    private static func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
    private static func swell(_ t: CGFloat) -> CGFloat { let wave = sin(.pi * t); return wave * wave }
    private static func easeOut(_ t: CGFloat) -> CGFloat { let rest = 1 - t; return 1 - rest * rest * rest }
}
