import AppKit
import Dispatch

@main
struct Checks {
    static func main() {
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

        let iterations = 10_000
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iterations {
            _ = frame(&recognizer, count: 0)
            precondition(swipe(&recognizer, dx: 0.016) == [.right])
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        print("Swipe and display checks passed. Synthetic recognition: \(Double(elapsed) / Double(iterations) / 1000) µs per sequence.")
    }
}
