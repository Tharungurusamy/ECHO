#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT/dist"
APP_SRC="$DIST_DIR/Echo.app"
DMG_OUT="$DIST_DIR/ECHO-macOS.dmg"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/echo-dmg-stage.XXXXXX")"

cleanup() {
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

"$ROOT/scripts/bundle-app.sh"

if [[ ! -d "$APP_SRC" ]]; then
    echo "error: expected bundled app at $APP_SRC" >&2
    exit 1
fi

cp -R "$APP_SRC" "$STAGE_DIR/Echo.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/README-Install.txt" <<'EOF'
ECHO Desktop Companion (macOS)
==============================

1. Drag Echo.app into Applications.
2. Double-click Echo.app to launch.
   (First launch of an ad-hoc build: Right-click -> Open -> Open.)
3. AI Setup (Keyless Local or Custom Engine):
   - Default uses Local Ollama (http://127.0.0.1:11434) with automatic
     model/endpoint customization in Settings -> Behavior -> Cognitive / AI.
   - Or choose Custom OpenAI-Compatible for MLX Server, LM Studio, Groq, or OpenRouter.
EOF

rm -f "$DMG_OUT"
echo "Creating compressed macOS disk image at $DMG_OUT..."
hdiutil create \
    -volname "ECHO" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_OUT" >/dev/null

hdiutil verify "$DMG_OUT" >/dev/null
DMG_SIZE="$(du -sh "$DMG_OUT" | awk '{print $1}')"
echo "DMG_READY: $DMG_OUT ($DMG_SIZE)"
