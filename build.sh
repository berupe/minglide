#!/bin/bash
# Compile, sign and verify a native bundle without installing or launching it.
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Run this build natively on an Apple Silicon Mac." >&2
    exit 1
fi

sdk="$(xcrun --sdk macosx --show-sdk-path)"
target=arm64-apple-macosx13.0
mkdir -p build
stage="$(mktemp -d "$PWD/build/.stage.XXXXXX")"
lock="$PWD/build/.publishing"
destination="$PWD/build/MinGlide.app"
publishing=false
keep_stage=false
cleanup() {
    if [[ "$publishing" == true ]]; then
        if [[ ! -e "$destination" && -d "$stage/previous.app" ]] &&
            ! /bin/mv "$stage/previous.app" "$destination"; then
            keep_stage=true
            echo "Previous build: $stage/previous.app" >&2
        fi
        rmdir "$lock"
    fi
    if [[ "$keep_stage" == false ]]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
app="$stage/MinGlide.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

xcrun clang -target "$target" -isysroot "$sdk" -O2 -Wall -Wextra -Werror \
    -c Sources/GlideMultitouchBridge.c -o "$stage/bridge.o"
xcrun swiftc -target "$target" -sdk "$sdk" -O -whole-module-optimization -warnings-as-errors \
    -module-cache-path "$PWD/build/.ModuleCache" -import-objc-header Sources/GlideMultitouchBridge.h \
    Sources/main.swift Sources/SwipeRecognizer.swift Sources/WindowSnap.swift Sources/SnapMotion.swift "$stage/bridge.o" \
    -o "$app/Contents/MacOS/MinGlide"
cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Assets/MinGlide.icns "$app/Contents/Resources/MinGlide.icns"
plutil -lint "$app/Contents/Info.plist"

/usr/bin/codesign --force --options runtime --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
/usr/bin/codesign --verify --strict --deep "$app"

if ! mkdir "$lock"; then
    echo "Another build is publishing MinGlide.app." >&2
    exit 1
fi
publishing=true
# Keep the previous build available until the new signed bundle is in place.
if [[ -e "$destination" ]]; then
    /bin/mv "$destination" "$stage/previous.app"
fi
/bin/mv "$app" "$destination"
echo "$destination"
