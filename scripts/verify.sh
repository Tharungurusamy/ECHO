#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEV_DIR="$(xcode-select -p)"
DEV_FW="$DEV_DIR/Library/Developer/Frameworks"
DEV_LIB="$DEV_DIR/Library/Developer/usr/lib"

echo "=== 1. Swift Build ==="
swift build --package-path "$ROOT"

echo "=== 2. Swift Test ==="
swift test --package-path "$ROOT" \
    -Xswiftc -F -Xswiftc "$DEV_FW" \
    -Xlinker -F -Xlinker "$DEV_FW" \
    -Xlinker -rpath -Xlinker "$DEV_FW" \
    -Xlinker -rpath -Xlinker "$DEV_LIB"

echo "=== 3. Bundle & Sign Echo.app ==="
"$ROOT/scripts/bundle-app.sh"

echo "=== All ECHO verification checks passed ==="
