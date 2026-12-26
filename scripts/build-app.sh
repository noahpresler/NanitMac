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
BRIDGE_FALLBACKS="${BRIDGE_FALLBACKS:-}"
BRIDGE_TOKEN="${BRIDGE_TOKEN:-}"

EXTRA_PLIST=""
if [ -n "$BRIDGE_URL" ]; then
  EXTRA_PLIST+="  <key>NanitBridgeURL</key><string>${BRIDGE_URL}</string>"$'\n'
fi
if [ -n "$BRIDGE_FALLBACKS" ]; then
  EXTRA_PLIST+="  <key>NanitBridgeFallbacks</key><string>${BRIDGE_FALLBACKS}</string>"$'\n'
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
  <string>3</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.2</string>
  <key>CFBundleExecutable</key>
  <string>NanitMac</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>NanitMac connects to your local nanit-bridge on your home network or Tailscale to show live nap status and video.</string>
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

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
  echo "Signing with: $SIGN_ID"
  codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
  codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
fi
rm -f "$ROOT/build/NanitMac.zip"
(cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent NanitMac.app NanitMac.zip)
echo "Built $APP_DIR and $ROOT/build/NanitMac.zip"
