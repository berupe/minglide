#!/bin/bash
# One-step install: test, build, copy to /Applications, open MinGlide and the permission pane.
# Nothing is downloaded. Override the folder with MINGLIDE_DEST; set MINGLIDE_NO_OPEN=1 to skip opening.
set -euo pipefail
cd "$(dirname "$0")"

dest="${MINGLIDE_DEST:-/Applications}"
app="$dest/MinGlide.app"

echo "Running checks…"
./Tests/run.sh
echo "Building…"
./build.sh

# Quit a running copy so it can be replaced.
if [[ -z "${MINGLIDE_DEST:-}" ]] && pgrep -xq MinGlide; then
    osascript -e 'quit app id "com.blakerupert.minglide"' 2>/dev/null || pkill -x MinGlide || true
    sleep 1
fi

mkdir -p "$dest"
rm -rf "$app"
/usr/bin/ditto build/MinGlide.app "$app"
/usr/bin/codesign --verify --strict --deep "$app"
echo "Installed $app"

if [[ "${MINGLIDE_NO_OPEN:-}" != 1 ]]; then
    open "$app"
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    cat <<'EOF'

Last step (macOS requires you to do this yourself):
  1. In the Accessibility list that just opened, turn on MinGlide.
     (On macOS 27.0–27.2.x it may be under "Device Control and Data Access".)
  2. Click the MinGlide icon in the menu bar and choose Resume Gestures.
  3. Swipe four fingers left or right on a window.

If your Mac also switches desktops on the swipe: System Settings → Trackpad →
More Gestures → set "Swipe between full-screen applications" to three fingers.
If a swipe also goes Back in the current app, turn "Swipe between pages" off there too.
EOF
fi
