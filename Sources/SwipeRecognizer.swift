// Adapted from Glide v2.4.0's TouchTracker and GestureProcessor (MIT). See LICENSE.
import Foundation

enum SwipeDirection {
    case left, right
}

struct SwipeRecognizer {
    private struct Frame {
        let x: Float
        let y: Float
        let spread: Float
        let coherence: Float
        let identifiers: Set<Int32>

        init(_ touches: UnsafeBufferPointer<GLDTouchPoint>) {
            var sumX: Float = 0, sumY: Float = 0
            var sumVx: Float = 0, sumVy: Float = 0, sumMag: Float = 0
            for touch in touches {
                sumX += touch.x
                sumY += touch.y
                sumVx += touch.vx
                sumVy += touch.vy
                sumMag += hypotf(touch.vx, touch.vy)
            }
            let count = Float(touches.count)
            let cx = sumX / count, cy = sumY / count
            x = cx
            y = cy
            spread = touches.reduce(0) { $0 + hypotf($1.x - cx, $1.y - cy) } / count
            let meanOfMags = sumMag / count
            coherence = meanOfMags > 0.001 ? hypotf(sumVx / count, sumVy / count) / meanOfMags : 1
            identifiers = Set(touches.map(\.identifier))
        }
    }

    private struct Candidate {
        let first: Frame
        var previousSpread: Float
        var cumulativeSpreadDelta: Float = 0
        var frameCount = 1
        var lockedAt: Frame?
    }

    private var candidate: Candidate?
    private var blockedUntilLift = false

    mutating func consume(_ points: UnsafePointer<GLDTouchPoint>?, count: Int32) -> SwipeDirection? {
        if count == 0 {
            self = Self()
            return nil
        }
        guard !blockedUntilLift else { return nil }
        guard count == 4, let points else {
            // Fewer than four can precede a chord, but a partial lift or any
            // fifth contact invalidates it until everyone lifts.
            if candidate != nil || count > 4 { block() }
            return nil
        }

        let touches = UnsafeBufferPointer(start: points, count: 4)
        let frame = Frame(touches)
        guard frame.identifiers.count == 4 else { return block() }
        guard var swipe = candidate else {
            // Glide's near-edge palm rejection, applied without treating a
            // fifth contact at the edge as absent.
            guard touches.allSatisfy({ $0.y >= 0.19 }) else { return block() }
            candidate = Candidate(first: frame, previousSpread: frame.spread)
            return nil
        }
        guard swipe.first.identifiers == frame.identifiers else { return block() }

        let frameDelta = abs(frame.spread - swipe.previousSpread)
        let spreadChange = abs(frame.spread - swipe.first.spread)
        let travel = hypotf(frame.x - swipe.first.x, frame.y - swipe.first.y)
        swipe.cumulativeSpreadDelta += frameDelta
        swipe.previousSpread = frame.spread
        swipe.frameCount += 1

        // Glide's candidate, pinch and coherence gates. There is only one
        // speed-independent rule per direction, so no speed classifier.
        guard frameDelta <= 0.012, swipe.cumulativeSpreadDelta < 0.015,
              frame.coherence >= 0.30,
              !(spreadChange > 0.002 && spreadChange > travel * 0.8) else { return block() }

        if let lockedAt = swipe.lockedAt {
            let dx = frame.x - lockedAt.x, dy = frame.y - lockedAt.y
            if hypotf(dx, dy) >= 0.014 {
                // A native vertical gesture must remain ineligible if the
                // user's hand subsequently drifts sideways before lifting.
                guard abs(dx) > abs(dy), spreadChange < 0.012, frame.coherence >= 0.55,
                      abs(frame.x - swipe.first.x) > abs(frame.y - swipe.first.y) else { return block() }
                block()
                return dx < 0 ? .left : .right
            }
        } else if swipe.frameCount >= 3 {
            if spreadChange > 0.002 && spreadChange > travel * 0.5 { return block() }
            if travel > spreadChange {
                swipe.lockedAt = frame
            } else if swipe.frameCount >= 8 {
                return block()
            }
        }
        candidate = swipe
        return nil
    }

    @discardableResult
    private mutating func block() -> SwipeDirection? {
        candidate = nil
        blockedUntilLift = true
        return nil
    }
}
