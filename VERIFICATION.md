# Verification

## Upstream audit

Reviewed Glide v2.4.0 at commit `c20557b7aa5f70eccd71677d939492758a1675ee` from a source-only fetch with checkout disabled. The annotated tag resolves to that commit. GitHub marks the commit signature verified. This audit used source and release workflow inspection without running Glide, its build script, or its release binary. [Release and commit](https://github.com/Vatsal057/Glide/releases/tag/v2.4.0)

| Area | Finding |
| --- | --- |
| Update authentication | Glide downloads over HTTPS and checks the DMG against a SHA-256 file from the same GitHub release when available. Releases with no checksum asset can still be installed. When present, the hash checks integrity against GitHub's release metadata and adds no independent publisher identity. See [UpdateChecker.swift](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/Sources/App/Internal/UpdateChecker.swift#L144-L170). |
| Signing and build | The builder prefers Developer ID Application, then Apple Development, then ad hoc. The public CI workflow provisions no signing identity or notarization credentials. Its signature check and the updater's `codesign --verify --deep --strict` check verify the bundle's seal with no requirement for a particular signer or team. The released DMG's actual signature was outside this source audit. See [build.sh](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/build.sh#L344-L405), [release workflow](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/.github/workflows/release.yml), and [UpdateInstaller.swift](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/Sources/App/Internal/UpdateInstaller.swift#L143-L152). |
| Quarantine | The updater invokes `xattr -cr` on the staged app before swapping it in. That recursively clears all extended attributes, including quarantine when present. The release notes also suggest it for a blocked install. See [UpdateInstaller.swift](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/Sources/App/Internal/UpdateInstaller.swift#L154-L174) and [release notes](https://github.com/Vatsal057/Glide/releases/tag/v2.4.0). |
| Dependencies and privileges | No third-party package manifests or runtime package dependencies. The build and release workflow use Apple tools and GitHub Actions referenced by major version. Glide also has an Apple Events entitlement, keyboard registration and monitors, broad gesture/mouse event taps, private WindowServer APIs, screen capture, synthetic input, and code paths that run shell commands, AppleScript, Shortcuts, and system preference changes. See [SECURITY.md](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/SECURITY.md) and [entitlements](https://github.com/Vatsal057/Glide/blob/c20557b7aa5f70eccd71677d939492758a1675ee/Glide.entitlements). |

## MinGlide scope and security

- **Extraction.** Glide’s input engine combines recognition with event suppression, click monitoring, configurable actions and other controllers. A narrow extraction gives the build an explicit source list. The app retains Glide's private C callback layout, contact-state filter, frame-rate and movement gating, centroid/spread/velocity-coherence math, candidate and pinch checks, near-edge palm rejection, and visible-frame tiling. The four-contact guard, full-lift rearm and public-AX focused-window selection are MinGlide changes.
- **Data flow.** Touch data is transient in the callback and gesture state. The C bridge forwards samples for exactly four active contacts, and only contact counts for other frames. The app queues a direction, timestamp and listener generation. Window reads are limited to the frontmost process ID, focused window reference, standard-window/fullscreen status and geometry. The app has no code for logging, storing input, reading titles or application contents, outbound networking, automatic updates, process execution, Apple Events, screen capture, clipboard access, global keyboard or mouse monitoring, or event suppression. Launch at login is an explicit menu action through Apple’s `SMAppService.mainApp`. There is no helper, agent or daemon in the bundle.
- **Permission and containment.** Accessibility is a broad OS grant even though MinGlide uses a narrow set of AX calls. Apple documents that App Sandbox restricts the cross-application Accessibility operations this utility requires. The bundle uses Hardened Runtime and zero custom entitlements. This app runs with normal user file and network privileges at the OS level. Hardened Runtime constrains code loading and injection. Review and build from source before granting AX access. [Apple DTS on App Sandbox](https://developer.apple.com/forums/thread/805556)
- **Failure handling.** Start, resume, menu open and attempted snaps check AX where relevant. After revocation, the next such check stops the listener. Revocation while idle may leave the listener attached until a check occurs. It cannot send a window change without a fresh trust check, and AX enforces its own permission. An unavailable framework or required symbol leaves gestures off. Invalid callback data cancels the chord or disables capture. Sleep stops capture. Wake and default-device re-enumeration use notifications and a bounded retry. Pause and quit unregister the callback and stop and release the device. The system framework stays mapped until exit to accommodate callbacks that were already in flight.
- **Compatibility.** The private touch ABI can change while keeping the same exported symbols. Symbol presence and bounds checks mitigate only detectable changes. The default device and the I/O Registry device class used for reconnection follow local macOS behavior. External trackpad selection and recovery require real-hardware confirmation. Because input passes through, macOS or another gesture utility may also act on a matching swipe. Cross-app window resizing is subject to the target app's size, timing and position constraints. MinGlide checks the result and attempts to restore the original frame when a snap is rejected, within what the target app supports.

## MinGlide 1.1.2 motion simplification

- The user reported that, with page swipes off, Back navigation appeared to stop while Drawer Soft Close still returned to the starting frame. Soft Close held in the same ChatGPT window. Genie-style also failed, and Tuck and Expand triggered an in-app tray change.
- The six bundled motions now move the window size directly toward the target size. Drawer keeps its 820 ms final glide and ends at the tile. Genie-style and Tuck and Expand fall back to the default Soft Close if either was saved in preferences.
- The signed 1.1.2 bundle launched in place. The synthetic tests passed and verify that every remaining motion advances its width and height toward the target without reversing. On December 9, 2026, the user confirmed that Drawer Soft Close held the snap in the same ChatGPT window.

## MinGlide 1.1.1 snap completion

- The reported case shows the ChatGPT window move to the left tile and then return to its starting frame. MinGlide 1.1.0 restored the original frame if its immediate final Accessibility read differed from the request.
- MinGlide 1.1.1 keeps a frame that has already arrived, then uses up to four 40 ms waits for delayed size and position updates before restoring the original. Focus loss, a new swipe, pause, sleep and display changes cancel pending completion.
- Synthetic checks passed for an already settled frame, a resize and move that become visible separately, a window clamped to its minimum size, and focus loss during the wait. The signed 1.1.1 bundle with the new icon verified and launched in place. The user reproduced the snap-back in the ChatGPT window on 1.1.1.

## MinGlide 1.1.0 motion update

- Motion updates use the existing Accessibility window position and size calls. A timer runs only during an active transition. Pause, quit, sleep and display changes cancel the timer. Normal window focus is checked before applying an animated frame. A second swipe reads a fresh frame.
- The app stores only three new local preferences, the motion style, speed and Slow Motion setting. The existing permission is sufficient for the implemented code path. The rebuild has a new ad hoc signature, so macOS may retain a stale Accessibility entry until it is removed and re-added.
- The synthetic suite passed for all eight profiles in both directions, including exact endpoint placement, display bounds, the retimed drawer keyframes and finishing dip, and speed scaling. The rebuilt arm64 bundle passed strict signature verification with an empty entitlement payload. The new bundle was relaunched in place, and a process snapshot showed zero Internet sockets.
- The user confirmed the app was working after re-adding the permission and restarting 1.1.0. The remaining hands-on checks are the menu and slider, each direction with the new motion profiles, a mid-animation reversal, a minimum-size window, and Reduce Motion.

## MinGlide 1.0.0 verification

- Built on Apple Silicon and macOS 27.2.1 (26B131) with Apple Swift 6.4.2, targeting macOS 13.0. The minimum deployment target was checked in the binary. Earlier macOS versions were outside this test.
- The test suite uses synthetic input. It covers left/right, one trigger per chord, partial lift, lower and higher contact counts, rolling contact placement, replaced contacts, vertical and off-axis gestures, pinch, palm rejection and slower swipes. It also covers display selection and visible rectangles with displays above, below and beside the primary.
- The C tests run under AddressSanitizer and UndefinedBehaviorSanitizer. They cover missing framework and missing symbols, the actual Mac's symbol table, malformed samples, jitter/rate gating, stale callbacks for another device, failed start and explicit cleanup with a mock device.

### Bundle and launch

- The bundle is 128 KiB on disk and contains one arm64 executable, the app plist, the MIT notice and the resource seal. Strict signature verification passed. The signature is ad hoc with Hardened Runtime and an empty entitlement payload. The identifier is `com.blakerupert.minglide`. This Mac has zero valid code-signing identities. The ad hoc designated requirement is a code hash. Use a consistent Developer ID Application identity when available for permission continuity across code changes. [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)
- Two builds of the final source with this toolchain produced the same code hash, `b33882a656d98a66b069c54740f0bf6f935a218c`. A code or toolchain change can alter it.
- Reviewed all executable sources, the plist and the build script. Mach-O dependencies resolve to Apple system frameworks and Swift/system libraries. Checked imports for network, process spawning, event taps, screen capture and clipboard entry points. The sole dynamically loaded framework is the fixed system MultitouchSupport path.
- Launched the bundle in place via macOS `open` and identified the process by its bundle ID and path. The test instance exited. No installation, privacy grant, login-item registration, or gesture settings changes were made.

### Idle performance and activity

| Check | Result without Accessibility |
| --- | --- |
| Final bundle, 10.030-second idle window | 0.00162% average CPU |
| Physical memory footprint | 12.73 MB peak of one-second samples. Resident size was 73.81 MB at the end, including shared mappings. |
| Disk activity | 0 bytes read, 0 bytes written, 0 logical writes from process counters during the sample. No writable regular-file descriptors at the snapshot. |
| Outbound network | 0 open Internet sockets in the process snapshot. Source/import inspection also found no network path. |
| Leak snapshot | `leaks` reported 0 leaks and 0 leaked bytes for the idle process. |
| Synthetic recognition | 2.13 µs per six-frame sequence over 10,000 iterations. This measures the recognizer and its test fixture generation. End-to-end touch delivery and AX latency were outside this measurement. |

Process snapshots and counters provide sampled observations. They do not trace every OS framework operation. The steady-state listener has no timer. Retries run only following relevant wake or device events.

## Manual acceptance on your Mac

Use a blank TextEdit document and ordinary system UI. This list is pending. Accessibility, setting changes and installation require your approval.

- [ ] Install the local bundle and confirm Accessibility is sufficient. After choosing Resume, try 20 swipes per direction at different speeds. Confirm exactly one snap each time, with no delayed snap on lift. Repeat after pausing and resuming. Check fast swipes, incidental palm contact, one to three fingers, five fingers, vertical swipes, scrolling, clicking and pinch. If macOS also switches Spaces, resolve the overlap using the Trackpad option in the README.
- [ ] Snap with the pointer on a different display from the focused window. Try windows spanning screens, a display above the primary, and the Dock at the left, right and bottom. Try a fullscreen window, a fixed-size dialog and a window whose minimum size exceeds half the display.
- [ ] Sleep and wake while active and while paused. If an external trackpad is part of your setup, disconnect and reconnect it and confirm the intended device works. Pause and Quit should leave other trackpad actions working normally.
- [ ] Revoke Accessibility while listening. Open the MinGlide menu or swipe, and confirm it reports the missing permission and leaves the window in place. Restore the grant if you want to continue.
- [ ] Turn on Launch at Login, complete any system approval, then sign out and in when convenient. Check that only one MinGlide icon appears. Turn the login item off and follow the README's removal steps to verify clean uninstall.
- [ ] With Accessibility enabled, repeat CPU and footprint sampling with the listener active. Measure responsiveness on real swipes, watch for memory growth over repeated swipes and sleep/wake cycles, and repeat process checks for sockets and disk writes.
