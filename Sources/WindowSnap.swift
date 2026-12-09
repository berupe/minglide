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
    private var completion: Task<Void, Never>?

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
            finish(next)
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
        completion?.cancel()
        completion = nil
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
            finish(active)
            return
        }

        // Some apps adjust the origin when resized. Correct it in the same
        // tick. When an app refuses an intermediate size, try the exact tile.
        if (sizeChanged && !Self.resize(active.window, to: nextFrame.size))
            || !Self.writePosition(active.window, nextFrame.origin) {
            stop()
            if AXIsProcessTrusted(), Self.isFocused(active) { finish(active) }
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

    private func finish(_ active: Animation) {
        completion = Task { [weak self] in
            await Self.completeTile(
                from: active.original, to: active.target,
                isFocused: { Self.isFocused(active) },
                readFrame: { Self.frame(active.window) },
                setSize: { Self.writeSize(active.window, $0) },
                setPosition: { Self.writePosition(active.window, $0) }
            )
            if !Task.isCancelled { self?.completion = nil }
        }
    }

    static func completeTile(
        from original: CGRect, to desired: CGRect,
        isFocused: () -> Bool,
        readFrame: () -> CGRect?,
        setSize: (CGSize) -> Bool,
        setPosition: (CGPoint) -> Bool,
        wait: () async -> Void = { try? await Task.sleep(for: .milliseconds(40)) }
    ) async {
        func canContinue() -> Bool { !Task.isCancelled && isFocused() }
        guard canContinue() else { return }
        let before = readFrame()
        if let before, approximatelyEqual(before, desired) { return }

        var waitsLeft = 4
        func observe(reserving reserve: Int, until matches: (CGRect) -> Bool) async -> Bool {
            while canContinue() {
                if let actual = readFrame(), matches(actual) { return true }
                guard waitsLeft > reserve else { return false }
                waitsLeft -= 1
                await wait()
            }
            return false
        }

        // Some apps acknowledge the resize before reporting it. Confirm the
        // size before moving, and reserve a read for an asynchronous move.
        if (before.map { sameSize($0.size, desired.size) } == true || setSize(desired.size)),
           await observe(reserving: 1, until: { sameSize($0.size, desired.size) }),
           canContinue(),
           setPosition(desired.origin),
           await observe(reserving: 0, until: { approximatelyEqual($0, desired) }) {
            return
        }

        guard canContinue(), let actual = readFrame(),
              !approximatelyEqual(actual, desired), !approximatelyEqual(actual, original) else { return }
        if !sameSize(actual.size, original.size) { _ = setSize(original.size) }
        if canContinue() { _ = setPosition(original.origin) }
    }

    private nonisolated static func close(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) <= 1
    }

    private nonisolated static func sameSize(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
        close(lhs.width, rhs.width) && close(lhs.height, rhs.height)
    }

    private nonisolated static func approximatelyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        close(lhs.minX, rhs.minX) && close(lhs.minY, rhs.minY) && sameSize(lhs.size, rhs.size)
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
        return sameSize(accepted, requested)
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
