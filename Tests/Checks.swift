import AppKit
import Dispatch

@main
struct Checks {
    @MainActor
    static func main() async {
        let starts: [Float] = [0.25, 0.37, 0.49, 0.61]

        func frame(_ recognizer: inout SwipeRecognizer, x: Float = 0, y: Float = 0,
                   vx: Float = 0.01, vy: Float = 0, pinch: Float = 0, bottom: Float = 0.55,
                   offset: Int32 = 0, count: Int32 = 4, reverseOrder: Bool = false) -> SwipeDirection? {
            guard count == 4 else { return recognizer.consume(nil, count: count) }
            var points = starts.enumerated().map { index, base in
                GLDTouchPoint(identifier: Int32(index) + offset,
                              x: base + x + Float(index - 1) * pinch, y: bottom + y, vx: vx, vy: vy)
            }
            if reverseOrder { points.reverse() }
            return points.withUnsafeBufferPointer { recognizer.consume($0.baseAddress, count: count) }
        }

        func swipe(_ recognizer: inout SwipeRecognizer, dx: Float, dy: Float = 0) -> [SwipeDirection] {
            (0..<6).compactMap { step in
                frame(&recognizer, x: Float(step) * dx, y: Float(step) * dy, vx: dx, vy: dy,
                      reverseOrder: step.isMultiple(of: 2))
            }
        }

        var recognizer = SwipeRecognizer()
        precondition(swipe(&recognizer, dx: 0.016) == [.right])
        precondition(frame(&recognizer, count: 3) == nil)
        precondition(swipe(&recognizer, dx: -0.018).isEmpty) // No rearm on partial lift.
        _ = frame(&recognizer, count: 0)
        precondition(swipe(&recognizer, dx: -0.016) == [.left])

        for count: Int32 in 1...3 {
            recognizer = SwipeRecognizer()
            for _ in 0..<10 { precondition(frame(&recognizer, count: count) == nil) }
        }
        recognizer = SwipeRecognizer()
        _ = frame(&recognizer, count: 5)
        precondition(swipe(&recognizer, dx: 0.016).isEmpty) // Five then four.
        _ = frame(&recognizer, count: 0)
        _ = frame(&recognizer, count: 3)
        precondition(swipe(&recognizer, dx: 0.016) == [.right]) // Rolling fourth landing.

        recognizer = SwipeRecognizer()
        precondition(swipe(&recognizer, dx: 0.004, dy: 0.018).isEmpty)
        precondition(swipe(&recognizer, dx: 0.019).isEmpty) // Sideways drift after vertical.
        recognizer = SwipeRecognizer()
        precondition(swipe(&recognizer, dx: -0.004, dy: -0.018).isEmpty)
        recognizer = SwipeRecognizer()
        precondition(swipe(&recognizer, dx: 0.006).contains(.right)) // Slow swipe.

        recognizer = SwipeRecognizer()
        for step in 0..<8 {
            precondition(frame(&recognizer, x: Float(step) * 0.001, pinch: Float(step) * 0.008) == nil)
        }
        recognizer = SwipeRecognizer()
        precondition(frame(&recognizer, bottom: 0.10) == nil)
        precondition(swipe(&recognizer, dx: 0.016).isEmpty)
        recognizer = SwipeRecognizer()
        precondition(frame(&recognizer) == nil)
        precondition(frame(&recognizer, x: 0.05, offset: 3) == nil)
        precondition(swipe(&recognizer, dx: 0.016).isEmpty)

        let primary = (frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                       visible: CGRect(x: 49, y: 0, width: 1391, height: 875))
        let above = (frame: CGRect(x: -320, y: 900, width: 1280, height: 800),
                     visible: CGRect(x: -320, y: 924, width: 1280, height: 751))
        let below = (frame: CGRect(x: 0, y: -800, width: 1280, height: 800),
                     visible: CGRect(x: 0, y: -764, width: 1280, height: 738))
        let beside = (frame: CGRect(x: -1200, y: 0, width: 1200, height: 800),
                      visible: CGRect(x: -1200, y: 0, width: 1160, height: 776))
        let screens = [primary, above, below, beside]

        precondition(WindowSnap.target(.left, window: CGRect(x: -200, y: -650, width: 400, height: 300), screens: screens)
                     == CGRect(x: -320, y: -775, width: 640, height: 751))
        precondition(WindowSnap.target(.right, window: CGRect(x: 400, y: 1050, width: 400, height: 300), screens: screens)
                     == CGRect(x: 640, y: 926, width: 640, height: 738))
        precondition(WindowSnap.target(.right, window: CGRect(x: -610, y: 130, width: 800, height: 500), screens: screens)
                     == CGRect(x: -620, y: 124, width: 580, height: 776))
        precondition(WindowSnap.target(.right, window: CGRect(x: 400, y: 240, width: 400, height: 300), screens: screens)
                     == CGRect(x: 744, y: 25, width: 696, height: 875))
        precondition(WindowSnap.target(.left, window: primary.frame, screens: screens) == nil)
        precondition(WindowSnap.target(.left, window: CGRect(x: 2200, y: 150, width: 400, height: 300), screens: screens) == nil)

        let usable = CGRect(x: -320, y: -775, width: 1280, height: 750)
        let floating = CGRect(x: 40, y: -570, width: 540, height: 385)
        let left = CGRect(x: -320, y: -775, width: 640, height: 750)
        let right = CGRect(x: 320, y: -775, width: 640, height: 750)
        let spanning = floating.offsetBy(dx: -500, dy: 15)
        let larger = CGRect(x: -280, y: -820, width: 930, height: 805)
        precondition(SnapMotion.allCases.count == 6)
        precondition(SnapMotion(rawValue: "Genie-style") == nil)
        precondition(SnapMotion(rawValue: "Tuck and Expand") == nil)
        for motion in SnapMotion.allCases {
            for (from, to) in [(floating, left), (floating, right), (spanning, right), (right, left), (larger, left)] {
                let bounds = usable.union(from)
                precondition(motion.frame(at: 0, from: from, to: to, within: usable) == from)
                precondition(motion.frame(at: 1, from: from, to: to, within: usable) == to)
                var previous = from
                for step in 1..<100 {
                    let rect = motion.frame(at: Double(step) / 100, from: from, to: to, within: usable)
                    precondition(rect.width > 0 && rect.height > 0)
                    precondition(bounds.insetBy(dx: -0.01, dy: -0.01).contains(rect))
                    precondition((min(previous.width, to.width) - 0.01...max(previous.width, to.width) + 0.01).contains(rect.width))
                    precondition((min(previous.height, to.height) - 0.01...max(previous.height, to.height) + 0.01).contains(rect.height))
                    previous = rect
                }
            }
        }
        func drawer(at ms: Double) -> CGRect {
            SnapMotion.drawer.frame(at: ms / 2112, from: floating, to: right, within: usable)
        }
        precondition(abs(drawer(at: 646).minX - (floating.minX + 0.76 * (right.minX - floating.minX))) < 0.001)
        precondition(abs(drawer(at: 1292).minX - (floating.minX + 0.85 * (right.minX - floating.minX))) < 0.001)
        precondition(drawer(at: 2112) == right)
        precondition(SnapMotion.drawer.duration == 2.112)
        precondition(SnapMotion.speed(0.1) == 0.5 && SnapMotion.speed(2) == 1.5)
        precondition(SnapMotion.speed(.nan) == 1)
        precondition(abs(SnapMotion.softClose.duration(speed: 0.5, slow: true) - 1.8) < 0.001)

        await checkSnapCompletion()

        let iterations = 10_000
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iterations {
            _ = frame(&recognizer, count: 0)
            precondition(swipe(&recognizer, dx: 0.016) == [.right])
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        print("Swipe, display, motion and completion checks passed. Synthetic recognition: \(Double(elapsed) / Double(iterations) / 1000) µs per sequence.")
    }

    @MainActor
    private static func checkSnapCompletion() async {
        let original = CGRect(x: 700, y: 70, width: 720, height: 690)
        let target = CGRect(x: 0, y: 25, width: 680, height: 750)

        await WindowSnap.completeTile(
            from: original, to: target, isFocused: { true }, readFrame: { target },
            setSize: { _ in preconditionFailure("A settled size should not be rewritten") },
            setPosition: { _ in preconditionFailure("A settled position should not be rewritten") },
            wait: { preconditionFailure("A settled frame should finish immediately") }
        )

        var actual = original
        var pendingSize: CGSize?
        var pendingOrigin: CGPoint?
        var waits = 0
        await WindowSnap.completeTile(
            from: original, to: target, isFocused: { true }, readFrame: { actual },
            setSize: { size in
                precondition(size == target.size && pendingSize == nil)
                pendingSize = size
                return true
            },
            setPosition: { origin in
                precondition(actual.size == target.size && origin == target.origin && pendingOrigin == nil)
                pendingOrigin = origin
                return true
            },
            wait: {
                waits += 1
                if waits == 3 { actual.size = pendingSize! }
                if waits == 4 { actual.origin = pendingOrigin! }
            }
        )
        precondition(actual == target && waits == 4)

        actual = CGRect(x: 500, y: 40, width: 700, height: 740)
        waits = 0
        await WindowSnap.completeTile(
            from: original, to: target, isFocused: { true }, readFrame: { actual },
            setSize: { size in
                if size == original.size { actual.size = size }
                return true // Acknowledge the target size but clamp to the app's minimum.
            },
            setPosition: { origin in
                precondition(origin == original.origin)
                actual.origin = origin
                return true
            },
            wait: { waits += 1 }
        )
        precondition(actual == original && waits == 3)

        actual = CGRect(origin: original.origin, size: target.size)
        var focused = true
        await WindowSnap.completeTile(
            from: original, to: target, isFocused: { focused }, readFrame: { actual },
            setSize: { _ in preconditionFailure("Focus loss should not cause a rollback") },
            setPosition: { origin in
                precondition(focused && origin == target.origin)
                return true
            },
            wait: { focused = false }
        )
        precondition(!focused && actual.origin == original.origin)
    }
}
