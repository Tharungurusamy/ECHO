#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/dist/Echo.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
PLIST_SRC="$ROOT/Resources/Info.plist.template"

echo "Building EchoApp (debug)..."
swift build --package-path "$ROOT" --product EchoApp

BIN_DIR="$(swift build --package-path "$ROOT" --show-bin-path)"
EXECUTABLE="$BIN_DIR/EchoApp"

if [[ ! -f "$EXECUTABLE" ]]; then
    echo "Error: Built executable not found at $EXECUTABLE" >&2
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/EchoApp"
chmod +x "$MACOS_DIR/EchoApp"
cp "$PLIST_SRC" "$CONTENTS_DIR/Info.plist"
if [[ -d "$ROOT/Resources/Config" ]]; then
    mkdir -p "$RESOURCES_DIR/Config"
    cp -R "$ROOT/Resources/Config/." "$RESOURCES_DIR/Config/"
fi
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "Ad-hoc signing $APP_DIR..."
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Bundled and signed: $APP_DIR"
