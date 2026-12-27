#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT/build/NanitMac.app"
CONTENTS="$APP_DIR/Contents"
ENTITLEMENTS="$ROOT/scripts/NanitMac.entitlements"

APP_VERSION="1.0.3"
APP_BUILD="4"
if [ -f "$ROOT/VERSION" ]; then
  # shellcheck disable=SC1091
  source "$ROOT/VERSION"
  APP_VERSION="${VERSION:-$APP_VERSION}"
  APP_BUILD="${BUILD:-$APP_BUILD}"
fi

echo "Building NanitMac v${APP_VERSION} (build ${APP_BUILD}, release)..."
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
UPDATE_FEED_URL="${UPDATE_FEED_URL:-}"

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
if [ -n "$UPDATE_FEED_URL" ]; then
  EXTRA_PLIST+="  <key>NanitUpdateFeedURL</key><string>${UPDATE_FEED_URL}</string>"$'\n'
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
  <string>${APP_BUILD}</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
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

# Prefer Developer ID Application (required for Apple notarization), fallback to Apple Development, then ad-hoc.
SIGN_ID="${CODESIGN_IDENTITY:-}"
IS_DEVELOPER_ID=0
if [ -z "$SIGN_ID" ]; then
  DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}' || true)"
  if [ -n "$DEV_ID" ]; then
    SIGN_ID="$DEV_ID"
    IS_DEVELOPER_ID=1
  else
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}' || true)"
  fi
elif [[ "$SIGN_ID" == *"Developer ID Application"* ]]; then
  IS_DEVELOPER_ID=1
fi

if [ -n "$SIGN_ID" ]; then
  echo "Signing with: $SIGN_ID (Hardened Runtime)"
  codesign --force --deep --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" \
    --sign "$SIGN_ID" "$APP_DIR"
else
  echo "Warning: no Apple signing certificate found; using ad-hoc signature."
  codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
fi

rm -f "$ROOT/build/NanitMac.zip"
(cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent NanitMac.app NanitMac.zip)

# Optional Apple Notarization + Stapling (runs automatically when Developer ID + ASC credentials are set).
NOTARY_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-}"
ASC_KEY_ID="${ASC_KEY_ID:-}"
ASC_KEY_PATH="${ASC_KEY_PATH:-}"

if [ -z "$ASC_ISSUER_ID" ] && [ -f "$HOME/.appstoreconnect/issuer_id" ]; then
  ASC_ISSUER_ID="$(tr -d '[:space:]' < "$HOME/.appstoreconnect/issuer_id")"
fi

if [ -z "$ASC_KEY_PATH" ]; then
  FIRST_KEY="$(ls "$HOME/.appstoreconnect/private_keys"/AuthKey_*.p8 2>/dev/null | head -n 1 || true)"
  if [ -n "$FIRST_KEY" ]; then
    ASC_KEY_PATH="$FIRST_KEY"
    if [ -z "$ASC_KEY_ID" ]; then
      ASC_KEY_ID="$(basename "$FIRST_KEY" | sed -E 's/^AuthKey_([^.]+)\.p8$/\1/')"
    fi
  fi
fi

if [ "$IS_DEVELOPER_ID" -eq 1 ] && { [ -n "$NOTARY_PROFILE" ] || { [ -n "$ASC_ISSUER_ID" ] && [ -n "$ASC_KEY_PATH" ] && [ -n "$ASC_KEY_ID" ]; }; }; then
  echo "Submitting to Apple notarization service..."
  if [ -n "$NOTARY_PROFILE" ]; then
    xcrun notarytool submit "$ROOT/build/NanitMac.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  else
    xcrun notarytool submit "$ROOT/build/NanitMac.zip" \
      --key "$ASC_KEY_PATH" \
      --key-id "$ASC_KEY_ID" \
      --issuer "$ASC_ISSUER_ID" \
      --wait
  fi
  echo "Stapling notarization ticket..."
  xcrun stapler staple "$APP_DIR"
  rm -f "$ROOT/build/NanitMac.zip"
  (cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent NanitMac.app NanitMac.zip)
  echo "Notarized and stapled $APP_DIR"
elif [ "${NOTARIZE:-0}" = "1" ]; then
  echo "Error: NOTARIZE=1 requested, but Developer ID Application cert or notarization credentials are missing." >&2
  exit 1
fi

echo "Built $APP_DIR and $ROOT/build/NanitMac.zip"
