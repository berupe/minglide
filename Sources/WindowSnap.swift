// Visible-frame tiling adapted from Glide v2.4.0 (MIT). See LICENSE.
import AppKit
import ApplicationServices

@MainActor
final class WindowSnap {
    private struct Animation {
        let app: AXUIElement
        let pid: pid_t
        let window: AXUIElement
        let original: CGRect
        let target: CGRect
        let usable: CGRect
        let motion: SnapMotion
        let duration: TimeInterval
        let startedAt: TimeInterval
        var lastFrame: CGRect
    }

    private var animation: Animation?
    private var timer: Timer?

    nonisolated static func target(_ direction: SwipeDirection, window: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect? {
        layout(direction, window: window, screens: screens)?.target
    }

    private nonisolated static func layout(_ direction: SwipeDirection, window: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> (target: CGRect, usable: CGRect)? {
        // AX measures from the top of the primary display. AppKit measures
        // from its bottom, even when another display extends above it.
        guard let primary = screens.first else { return nil }
        let windowInAppKit = CGRect(x: window.minX, y: primary.frame.maxY - window.maxY,
                                   width: window.width, height: window.height)
        var selected: (frame: CGRect, visible: CGRect)?
        var largestArea: CGFloat = 0
        for screen in screens {
            let overlap = screen.frame.intersection(windowInAppKit)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > largestArea || (area > 0 && area == largestArea &&
                screen.frame.contains(CGPoint(x: windowInAppKit.midX, y: windowInAppKit.midY))) {
                largestArea = area
                selected = screen
            }
        }
        guard let selected, !approximatelyEqual(windowInAppKit, selected.frame) else { return nil }
        let usable = selected.visible
        guard usable.width >= 2, usable.height > 0 else { return nil }
        let split = usable.minX + (usable.width / 2).rounded(.down)
        let x = direction == .left ? usable.minX : split
        let width = direction == .left ? split - x : usable.maxX - split
        let top = primary.frame.maxY - usable.maxY
        return (CGRect(x: x, y: top, width: width, height: usable.height),
                CGRect(x: usable.minX, y: top, width: usable.width, height: usable.height))
    }

    func snap(_ direction: SwipeDirection, motion: SnapMotion, speed: Double, slow: Bool) {
        stop()
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return }

        // AX messaging runs only on a recognized gesture. Bound waits on an
        // unresponsive application so it cannot indefinitely stall the menu.
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementSetMessagingTimeout(system, 0.15) == .success else { return }
        let app = AXUIElementCreateApplication(pid)
        guard let window = Self.focusedWindow(app),
              Self.read(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              Self.read(window, "AXFullScreen") as? Bool != true,
              Self.isSettable(window, kAXSizeAttribute), Self.isSettable(window, kAXPositionAttribute),
              let original = Self.frame(window),
              let layout = Self.layout(direction, window: original,
                                       screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) }),
              !Self.approximatelyEqual(original, layout.target),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }

        let next = Animation(app: app, pid: pid, window: window, original: original, target: layout.target,
                             usable: layout.usable, motion: motion, duration: motion.duration(speed: speed, slow: slow),
                             startedAt: ProcessInfo.processInfo.systemUptime, lastFrame: original)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            Self.finish(next)
            return
        }
        animation = next
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        timer.tolerance = 0.002
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        animation = nil
    }

    private func advance() {
        guard var active = animation else { return stop() }
        let fraction = (ProcessInfo.processInfo.systemUptime - active.startedAt) / active.duration
        let final = fraction >= 1 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let nextFrame = active.motion.frame(at: fraction, from: active.original, to: active.target,
                                            within: active.usable)
        let sizeChanged = abs(nextFrame.width - active.lastFrame.width) >= 0.5
            || abs(nextFrame.height - active.lastFrame.height) >= 0.5
        let positionChanged = abs(nextFrame.minX - active.lastFrame.minX) >= 0.5
            || abs(nextFrame.minY - active.lastFrame.minY) >= 0.5
        guard final || sizeChanged || positionChanged else { return }
        guard Self.isFocused(active) else { return stop() }

        if final {
            stop()
            Self.finish(active)
            return
        }

        // Some apps adjust the origin when resized. Correct it in the same
        // tick. When an app refuses an intermediate size, try the exact tile.
        if (sizeChanged && !Self.resize(active.window, to: nextFrame.size))
            || !Self.writePosition(active.window, nextFrame.origin) {
            stop()
            if AXIsProcessTrusted(), Self.isFocused(active) { Self.finish(active) }
            return
        }
        active.lastFrame.origin = nextFrame.origin
        if sizeChanged { active.lastFrame.size = nextFrame.size }
        animation = active
    }

    private static func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
        guard let focused = read(app, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
    }

    private static func isFocused(_ active: Animation) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == active.pid,
              let window = focusedWindow(active.app) else { return false }
        return CFEqual(window, active.window)
    }

    private static func finish(_ active: Animation) {
        let window = active.window
        let desired = active.target
        let original = active.original
        // Check the resulting size before moving a window an app constrains.
        // Some apps move while resizing, so restore the original frame on
        // failure where the target still accepts AX setters.
        guard isFocused(active) else { return }
        if resize(window, to: desired.size),
           isFocused(active),
           writePosition(window, desired.origin),
           let actual = frame(window), approximatelyEqual(actual, desired) { return }

        if let actual = frame(window), !approximatelyEqual(actual, original), AXIsProcessTrusted(), isFocused(active) {
            if !close(actual.width, original.width) || !close(actual.height, original.height) {
                _ = writeSize(window, original.size)
            }
            _ = writePosition(window, original.origin)
        }
    }

    private nonisolated static func close(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) <= 1
    }

    private nonisolated static func approximatelyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        close(lhs.minX, rhs.minX) && close(lhs.minY, rhs.minY) &&
        close(lhs.width, rhs.width) && close(lhs.height, rhs.height)
    }

    private static func read(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func isSettable(_ window: AXUIElement, _ attribute: String) -> Bool {
        var allowed = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, attribute as CFString, &allowed) == .success && allowed.boolValue
    }

    private static func frame(_ window: AXUIElement) -> CGRect? {
        guard let position = read(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = size(window) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              point.x.isFinite, point.y.isFinite else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static func size(_ window: AXUIElement) -> CGSize? {
        guard let dimensions = read(window, kAXSizeAttribute),
              CFGetTypeID(dimensions) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    private static func resize(_ window: AXUIElement, to requested: CGSize) -> Bool {
        guard writeSize(window, requested), let accepted = size(window) else { return false }
        return close(accepted.width, requested.width) && close(accepted.height, requested.height)
    }

    private static func writeSize(_ window: AXUIElement, _ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
    }

    private static func writePosition(_ window: AXUIElement, _ point: CGPoint) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }
}
