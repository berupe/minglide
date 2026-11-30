// Visible-frame tiling adapted from Glide v2.4.0 (MIT). See LICENSE.
import AppKit
import ApplicationServices

enum WindowSnap {
    static func target(_ direction: SwipeDirection, window: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect? {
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
        return CGRect(x: x, y: primary.frame.maxY - usable.maxY, width: width, height: usable.height)
    }

    @MainActor
    static func snap(_ direction: SwipeDirection) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return }

        // AX messaging runs only on a recognized gesture. Bound waits on an
        // unresponsive application so it cannot indefinitely stall the menu.
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementSetMessagingTimeout(system, 0.15) == .success else { return }
        let app = AXUIElementCreateApplication(pid)
        guard let focused = read(app, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return }
        let window = focused as! AXUIElement
        guard read(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              read(window, "AXFullScreen") as? Bool != true,
              isSettable(window, kAXSizeAttribute), isSettable(window, kAXPositionAttribute),
              let original = frame(window),
              let desired = target(direction, window: original, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) }),
              !approximatelyEqual(original, desired),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }

        // Check the resulting size before moving a window an app constrains.
        // Some apps move while resizing, so restore the original frame on
        // failure where the target still accepts AX setters.
        let resized = writeSize(window, desired.size)
        if resized, let afterResize = frame(window), close(afterResize.width, desired.width),
           close(afterResize.height, desired.height),
           NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
           writePosition(window, desired.origin),
           let actual = frame(window), approximatelyEqual(actual, desired) { return }

        if let actual = frame(window), !approximatelyEqual(actual, original), AXIsProcessTrusted() {
            if !close(actual.width, original.width) || !close(actual.height, original.height) {
                _ = writeSize(window, original.size)
            }
            _ = writePosition(window, original.origin)
        }
    }

    private static func close(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) <= 1
    }

    private static func approximatelyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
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
              let dimensions = read(window, kAXSizeAttribute), CFGetTypeID(dimensions) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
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
