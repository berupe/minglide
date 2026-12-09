import AppKit
import ApplicationServices
import IOKit
import ServiceManagement

// The C bridge serializes all callback access. Only a direction and capture
// generation cross to the main queue, never individual touch samples.
nonisolated(unsafe) private var recognizer = SwipeRecognizer()
nonisolated(unsafe) private var recognizerGeneration: UInt64 = 0

private let receiveTouch: GLDTFrameCallback = { points, count, generation in
    if recognizerGeneration != generation || count < 0 {
        recognizer = SwipeRecognizer()
        recognizerGeneration = generation
    }

    if count < 0 {
        DispatchQueue.main.async { MinGlide.shared.invalidTrackpadData(generation) }
    } else if let direction = recognizer.consume(points, count: count) {
        let capturedAt = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { MinGlide.shared.snap(direction, generation, capturedAt) }
    }
}

@MainActor
private final class MinGlide: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = MinGlide()

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let toggle = NSMenuItem(title: "", action: #selector(toggleGestures), keyEquivalent: "")
    private let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private let loginApproval = NSMenuItem(title: "Approve in System Settings → Login Items", action: nil, keyEquivalent: "")
    private let windowSnap = WindowSnap()
    private let motionMenu = NSMenu(title: "Motion")
    private let slowItem = NSMenuItem(title: "Slow Motion", action: #selector(toggleSlowMotion), keyEquivalent: "")
    private let speedLabel = NSTextField(labelWithString: "")
    private lazy var speedSlider = NSSlider(value: 1, minValue: 0.5, maxValue: 1.5,
                                            target: self, action: #selector(changeMotionSpeed(_:)))
    private let defaults = UserDefaults.standard
    private var motion: SnapMotion {
        SnapMotion(rawValue: defaults.string(forKey: "motionStyle") ?? "") ?? .softClose
    }
    private var motionSpeed: Double { SnapMotion.speed(defaults.double(forKey: "motionSpeed")) }
    private var slowMotion: Bool { defaults.bool(forKey: "motionSlow") }
    private var generation: UInt64 = 0
    private var wantsGestures = true
    private var listening = false
    private var sleeping = false
    private var pendingRetry: DispatchWorkItem?

    private var hardwarePort: IONotificationPortRef?
    private var arrived: io_iterator_t = 0
    private var removed: io_iterator_t = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["motionSpeed": 1.0])
        let menu = NSMenu()
        menu.delegate = self
        let quit = NSMenuItem(title: "Quit MinGlide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        for item in [status, toggle, .separator(), makeMotionMenu(), login, loginApproval, .separator(), quit] {
            menu.addItem(item)
        }
        toggle.target = self
        login.target = self
        statusItem.menu = menu

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        startInput()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        stopInput()
        stopWatchingTrackpads()
    }

    func menuWillOpen(_ menu: NSMenu) {
        if listening && !AXIsProcessTrusted() { permissionMissing() }
        let serviceStatus = SMAppService.mainApp.status
        login.state = serviceStatus == .enabled ? .on : serviceStatus == .requiresApproval ? .mixed : .off
        loginApproval.isHidden = serviceStatus != .requiresApproval
    }

    @objc private func toggleGestures() {
        if wantsGestures {
            wantsGestures = false
            stopInput()
            stopWatchingTrackpads()
            show("Gestures paused")
        } else {
            wantsGestures = true
            startInput()
        }
    }

    private func makeMotionMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "Motion", action: nil, keyEquivalent: "")
        motionMenu.autoenablesItems = false
        for style in SnapMotion.allCases {
            let choice = NSMenuItem(title: style.rawValue, action: #selector(chooseMotion(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = style.rawValue
            motionMenu.addItem(choice)
        }
        motionMenu.addItem(.separator())

        let row = NSView(frame: NSRect(x: 0, y: 0, width: 208, height: 46))
        speedLabel.frame = NSRect(x: 16, y: 25, width: 176, height: 17)
        speedSlider.frame = NSRect(x: 16, y: 3, width: 176, height: 22)
        speedSlider.isContinuous = false
        speedSlider.setAccessibilityLabel("Animation speed")
        row.addSubview(speedLabel)
        row.addSubview(speedSlider)
        let speedItem = NSMenuItem(title: "Speed", action: nil, keyEquivalent: "")
        speedItem.view = row
        motionMenu.addItem(speedItem)
        slowItem.target = self
        motionMenu.addItem(slowItem)
        item.submenu = motionMenu
        syncMotionMenu()
        return item
    }

    @objc private func chooseMotion(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        defaults.set(name, forKey: "motionStyle")
        syncMotionMenu()
    }

    @objc private func changeMotionSpeed(_ sender: NSSlider) {
        defaults.set(SnapMotion.speed(sender.doubleValue), forKey: "motionSpeed")
        syncMotionMenu()
    }

    @objc private func toggleSlowMotion() {
        defaults.set(!slowMotion, forKey: "motionSlow")
        syncMotionMenu()
    }

    private func syncMotionMenu() {
        for item in motionMenu.items where item.representedObject is String {
            item.state = item.title == motion.rawValue ? .on : .off
        }
        slowItem.state = slowMotion ? .on : .off
        speedSlider.doubleValue = motionSpeed
        speedLabel.stringValue = "Speed  " + motionSpeed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t change Launch at Login"
            alert.informativeText = "Check System Settings → General → Login Items. If you’re running from the build folder, move MinGlide to Applications first."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func willSleep() {
        sleeping = true
        stopInput()
    }

    @objc private func didWake() {
        sleeping = false
        if wantsGestures { scheduleRestart(retries: 3) }
    }

    @objc private func displayChanged() {
        windowSnap.stop()
    }

    private func startInput(retries: Int = 0) {
        guard wantsGestures, !sleeping, !listening else { return }
        guard AXIsProcessTrusted() else { return permissionMissing() }
        generation &+= 1
        let result = GLDTStart(receiveTouch, generation)
        switch Int(result) {
        case GLDTAvailable:
            listening = true
            watchTrackpads()
            show("Gestures active")
        case GLDTDeviceUnavailable:
            watchTrackpads()
            show("Trackpad unavailable")
            if retries > 0 { scheduleRestart(retries: retries - 1) }
        default:
            wantsGestures = false
            stopWatchingTrackpads()
            show("Trackpad API unavailable")
        }
    }

    private func scheduleRestart(retries: Int = 0) {
        guard wantsGestures, !sleeping else { return }
        stopInput()
        show("Reconnecting trackpad…")
        let task = DispatchWorkItem { [weak self] in
            self?.pendingRetry = nil
            self?.startInput(retries: retries)
        }
        pendingRetry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: task)
    }

    private func stopInput() {
        windowSnap.stop()
        pendingRetry?.cancel()
        pendingRetry = nil
        generation &+= 1
        listening = false
        GLDTStop()
    }

    private func permissionMissing() {
        wantsGestures = false
        stopInput()
        stopWatchingTrackpads()
        show("Accessibility permission required")
    }

    func invalidTrackpadData(_ capture: UInt64) {
        guard listening, capture == generation else { return }
        wantsGestures = false
        stopInput()
        stopWatchingTrackpads()
        show("Incompatible trackpad data")
    }

    func snap(_ direction: SwipeDirection, _ capture: UInt64, _ capturedAt: TimeInterval) {
        guard listening, capture == generation else { return }
        guard AXIsProcessTrusted() else { return permissionMissing() }
        guard ProcessInfo.processInfo.systemUptime - capturedAt <= 0.25 else { return }
        windowSnap.snap(direction, motion: motion, speed: motionSpeed, slow: slowMotion)
    }

    private func show(_ title: String) {
        status.title = title
        toggle.title = wantsGestures ? "Pause Gestures" : "Resume Gestures"
        statusItem.button?.image = NSImage(systemSymbolName: listening ? "rectangle.split.2x1" : "pause.circle",
                                          accessibilityDescription: "MinGlide")
        statusItem.button?.toolTip = "MinGlide — " + title
    }

    // Registry arrival/removal signals only. No HID input reports or device
    // properties are read here. The default device is still Glide's selection.
    private func watchTrackpads() {
        guard hardwarePort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        hardwarePort = port
        IONotificationPortSetDispatchQueue(port, .main)

        let callback: IOServiceMatchingCallback = { _, iterator in
            MainActor.assumeIsolated {
                if MinGlide.drain(iterator) { MinGlide.shared.scheduleRestart(retries: 3) }
            }
        }
        guard IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
                  IOServiceMatching("AppleMultitouchDevice"), callback, nil, &arrived) == KERN_SUCCESS,
              IOServiceAddMatchingNotification(port, kIOTerminatedNotification,
                  IOServiceMatching("AppleMultitouchDevice"), callback, nil, &removed) == KERN_SUCCESS else {
            stopWatchingTrackpads()
            return
        }
        _ = Self.drain(arrived)
        _ = Self.drain(removed)
    }

    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var found = false
        var service = IOIteratorNext(iterator)
        while service != 0 {
            found = true
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return found
    }

    private func stopWatchingTrackpads() {
        if arrived != 0 { IOObjectRelease(arrived) }
        if removed != 0 { IOObjectRelease(removed) }
        arrived = 0
        removed = 0
        if let hardwarePort { IONotificationPortDestroy(hardwarePort) }
        hardwarePort = nil
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = MinGlide.shared
    app.run()
}
