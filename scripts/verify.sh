#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEV_DIR="$(xcode-select -p)"
DEV_FW="$DEV_DIR/Library/Developer/Frameworks"
DEV_LIB="$DEV_DIR/Library/Developer/usr/lib"

echo "=== 0. Module Boundary Verification ==="
if grep -rnE "import (AppKit|SpriteKit|SwiftUI|Security|EchoBridge|EchoPlatform|EchoPresence)" "$ROOT/Sources/EchoBehaviour" \
   || grep -rnE "import (EchoBridge|EchoPlatform|Security)" "$ROOT/Sources/EchoPresence" \
   || grep -rn "/v1/cognitive" "$ROOT/Sources/EchoBehaviour" "$ROOT/Sources/EchoPresence"; then
    echo "error: module boundary violation detected" >&2
    exit 1
fi
echo "BOUNDARY_CLEAN"

echo "=== 1. Swift Build ==="
swift build --package-path "$ROOT"

echo "=== 2. Swift Test (Sequential) ==="
swift test --no-parallel --package-path "$ROOT" \
    -Xswiftc -F -Xswiftc "$DEV_FW" \
    -Xlinker -F -Xlinker "$DEV_FW" \
    -Xlinker -rpath -Xlinker "$DEV_FW" \
    -Xlinker -rpath -Xlinker "$DEV_LIB"

echo "=== 3. Python Backend Lint & Test (echo_core) ==="
if [[ -x "$ROOT/backend/.venv/bin/ruff" && -x "$ROOT/backend/.venv/bin/pytest" ]]; then
    "$ROOT/backend/.venv/bin/ruff" check "$ROOT/backend/echo_core" "$ROOT/backend/tests"
    "$ROOT/backend/.venv/bin/pytest" -q "$ROOT/backend/tests"
else
    echo "error: backend/.venv not bootstrapped (missing ruff or pytest)" >&2
    exit 1
fi

echo "=== 4. Bundle & Strict Codesign Verify Echo.app ==="
"$ROOT/scripts/bundle-app.sh"
codesign --verify --deep --strict "$ROOT/dist/Echo.app"
echo "CODESIGN_STRICT_OK"

echo "=== All ECHO verification checks passed ==="
