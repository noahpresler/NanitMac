#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/build/NanitMac.app"
CONTENTS="$APP_DIR/Contents"

echo "Building NanitMac (release)..."
cd "$ROOT"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/NanitMac"
BUNDLE_RES="$BIN_DIR/NanitMac_NanitMac.bundle"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BIN" "$CONTENTS/MacOS/NanitMac"
if [ -d "$BUNDLE_RES" ]; then
  cp -R "$BUNDLE_RES" "$CONTENTS/Resources/"
fi

BRIDGE_URL="${BRIDGE_URL:-}"
BRIDGE_TOKEN="${BRIDGE_TOKEN:-}"

EXTRA_PLIST=""
if [ -n "$BRIDGE_URL" ]; then
  EXTRA_PLIST+="  <key>NanitBridgeURL</key><string>${BRIDGE_URL}</string>"$'\n'
fi
if [ -n "$BRIDGE_TOKEN" ]; then
  EXTRA_PLIST+="  <key>NanitBridgeToken</key><string>${BRIDGE_TOKEN}</string>"$'\n'
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>NanitMac</string>
  <key>CFBundleDisplayName</key>
  <string>Miara Nap Monitor</string>
  <key>CFBundleIdentifier</key>
  <string>com.getmiara.nanitmac</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleExecutable</key>
  <string>NanitMac</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
${EXTRA_PLIST}</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
rm -f "$ROOT/build/NanitMac.zip"
(cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent NanitMac.app NanitMac.zip)
echo "Built $APP_DIR and $ROOT/build/NanitMac.zip"
