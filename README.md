# MinGlide

A minimal, privacy-first macOS window-snapping utility. Four fingers left or right snap the focused window to that half of its current display. The menu bar has Pause or Resume, Launch at Login, and Quit. MinGlide is built for Apple Silicon, with macOS 13 as the deployment minimum. See [verification](VERIFICATION.md) for what has been tested on this Mac.

## Quick install

Paste this into Claude Code or Codex on an Apple Silicon Mac:

> Clone https://github.com/berupe/minglide at tag v1.1.2. Read install.sh and the app’s code, tell me in two lines what it does, and check that nothing in it connects to the internet, downloads anything, or records what I do. If it’s clean, run install.sh and walk me through turning on the permission.

Or run `./install.sh` yourself. It runs the checks, builds the app, copies it to `/Applications`, and opens the permission pane. Then follow steps 2–3 below.

## Install and use

1. Copy the locally built `build/MinGlide.app` to `/Applications` and open it.
2. In System Settings → Privacy & Security, open **Accessibility**. On macOS 27.0–27.2.x, look for **Device Control and Data Access**, which is a broader system permission. Add and enable the exact copy of MinGlide you opened. Then choose **Resume Gestures** from its menu bar icon. Wait for the menu to say **Gestures active** before testing. [Apple’s explanation of the permission changes](https://developer.apple.com/news/?id=oqng0zjk)
3. Test left and right swipes with a blank, resizable window. The Dock and menu bar remain outside the snap area. If a window spans displays, the display with the largest overlap wins. Unsupported windows may stay where they are.
4. To start automatically at login, choose **Launch at Login**. If macOS requests approval, check System Settings → General → Login Items. Pause lasts for the current run.

If macOS also switches Spaces on a swipe, check System Settings → Trackpad → More Gestures → Swipe between full-screen applications. If you want MinGlide to have the four-finger swipe to itself, choose three fingers for the system gesture or turn that system gesture off. MinGlide passes native input through and makes no changes to your gesture settings.

## Motion

Open **Motion** from the menu bar icon. Choose one of the six styles and adjust **Speed** from 0.5× to 1.5×. **Slow Motion** triples the duration at the selected speed. MinGlide remembers these three choices. Soft Close is the default. Drawer Soft Close finishes at the tile after its 820 ms final glide.

A second swipe redirects the focused window from its current frame. Reduce Motion in macOS uses an immediate snap. If an app refuses an intermediate size, MinGlide tries the final tile directly.

If a swipe also goes Back in the current app, try setting **Swipe between pages** to **Off** under **System Settings → Trackpad → More Gestures**.

## Rebuild and sign

On this Mac, with current Xcode Command Line Tools, run:

```sh
./Tests/run.sh
./build.sh
```

The build uses only the local toolchain and writes `build/MinGlide.app`. Quit the installed copy before replacing it. There are no downloaded packages or build-time network requests.

The default signature is ad hoc and uses Hardened Runtime. Keep the installed app at the same path. If you rebuild and macOS stops recognizing its Accessibility grant, remove the old entry and add the replacement. For continuity across code changes, use the same existing Developer ID Application identity for each build:

```sh
security find-identity -v -p codesigning
SIGN_IDENTITY='<identity from the listing>' ./build.sh
codesign -d -r- build/MinGlide.app
```

This is a local build. If macOS blocks a copy you obtained elsewhere, build from the reviewed source on your Mac.

## Recover or uninstall

- **Permission required even after enabling MinGlide** — Quit MinGlide. In the permission pane, select the MinGlide entry and click **−**. Click **+**, select the current MinGlide.app, and enable it. Reopen that same copy. macOS can keep the entry for an earlier ad hoc signature even when the current build lives at the same path.
- **Trackpad unavailable after sleep or reconnection** — Give the device a few seconds to reconnect. If it stays unavailable, pause and resume MinGlide from the menu. If this persists, quit and reopen MinGlide.
- **Trackpad API unavailable after a macOS update** — Use native macOS window tiling while checking for a compatibility fix. Resume after rebuilding and repeating the checks in [VERIFICATION.md](VERIFICATION.md).
- **Uninstall** — Turn off Launch at Login in MinGlide or remove it under System Settings → General → Login Items. Quit the app, remove its Accessibility entry, then move MinGlide.app to Trash.

## Incorporate a Glide compatibility fix

MinGlide incorporates code from [Glide v2.4.0](https://github.com/Vatsal057/Glide/tree/c20557b7aa5f70eccd71677d939492758a1675ee), commit `c20557b7aa5f70eccd71677d939492758a1675ee`, under the [MIT license](LICENSE).

Review the new upstream release and its exact commit first. Compare the changes to `Sources/Gestures/Components/GlideMultitouchBridge.c` and `.h`, `TouchTracker.swift`, and `GestureProcessor.swift`. Port only the compatibility change for device discovery, the callback ABI, lifecycle, or four-finger recognition. Keep the system framework path fixed, retain the release and teardown checks, document the new source commit, and rerun the synthetic tests and the physical checks. MinGlide’s executable is built from the explicit source list in `build.sh`.
