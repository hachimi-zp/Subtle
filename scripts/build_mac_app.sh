#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MACOS_DIR="$ROOT_DIR/macos"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Subtle.app"
DMG_PATH="$DIST_DIR/Subtle-macOS-arm64.dmg"

echo "==> 1. Generating macOS AppIcon.icns and Windows AppIcon.ico..."
python3 "$ROOT_DIR/scripts/make_icon.py"

echo "==> 2. Building Subtle (release)..."
cd "$MACOS_DIR"
swift build -c release --product Subtle

BIN_PATH="$(swift build -c release --show-bin-path)/Subtle"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> 3. Assembling Subtle.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources/shared"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/Subtle"
chmod +x "$APP_BUNDLE/Contents/MacOS/Subtle"
cp "$MACOS_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$MACOS_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Bundle shared cross-platform language assets
cp "$ROOT_DIR/shared/dictionary.tsv" "$APP_BUNDLE/Contents/Resources/shared/"
cp "$ROOT_DIR/shared/phrases.json" "$APP_BUNDLE/Contents/Resources/shared/"
cp "$ROOT_DIR/shared/stopwords.json" "$APP_BUNDLE/Contents/Resources/shared/"
cp "$ROOT_DIR/shared/app_scenes.json" "$APP_BUNDLE/Contents/Resources/shared/"
cp "$ROOT_DIR/shared/prompts.json" "$APP_BUNDLE/Contents/Resources/shared/"

echo "==> 4. Ad-hoc signing Subtle.app..."
codesign --force --deep --sign - --identifier "com.subtle.app" "$APP_BUNDLE"

if [[ "${BUILD_DMG:-0}" == "1" ]]; then
  echo "==> 5. Creating drag-to-Applications DMG..."
  STAGE_DIR="$(mktemp -d)"
  cp -R "$APP_BUNDLE" "$STAGE_DIR/Subtle.app"
  ln -s /Applications "$STAGE_DIR/Applications"
  rm -f "$DMG_PATH"
  hdiutil create -volname "Subtle 潜幕" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"
  rm -rf "$STAGE_DIR"
  echo "    DMG created at: $DMG_PATH"
fi

echo "==> Done! App bundle created at:"
echo "    $APP_BUNDLE"
