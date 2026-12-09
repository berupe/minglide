#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
xcrun clang -Wall -Wextra -Werror -g -fsanitize=address,undefined Tests/BridgeTests.c -o "$scratch/bridge-tests"
"$scratch/bridge-tests"
xcrun swiftc -O -warnings-as-errors -module-cache-path "$scratch/ModuleCache" \
    -import-objc-header Sources/GlideMultitouchBridge.h \
    Sources/SwipeRecognizer.swift Sources/WindowSnap.swift Sources/SnapMotion.swift Tests/Checks.swift -o "$scratch/checks"
"$scratch/checks"
