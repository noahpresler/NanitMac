#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

KEY_FILE="${NANIT_RELEASE_KEY_FILE:-$HOME/.nanitmac-release-key}"
REPO="${GITHUB_REPO:-noahpresler/NanitMac}"
NOTES="${RELEASE_NOTES:-Bug fixes and improvements.}"

if [ ! -f "$KEY_FILE" ]; then
  echo "Error: Ed25519 release signing key not found at $KEY_FILE" >&2
  exit 1
fi

# Optional positional arg bumps VERSION and increments BUILD automatically.
if [ $# -ge 1 ]; then
  NEW_VERSION="$1"
  CURRENT_BUILD=0
  if [ -f "$ROOT/VERSION" ]; then
    # shellcheck disable=SC1091
    source "$ROOT/VERSION"
    CURRENT_BUILD="${BUILD:-0}"
  fi
  NEW_BUILD=$((CURRENT_BUILD + 1))
  printf 'VERSION=%s\nBUILD=%s\n' "$NEW_VERSION" "$NEW_BUILD" > "$ROOT/VERSION"
  echo "Updated VERSION -> ${NEW_VERSION} (build ${NEW_BUILD})"
fi

# shellcheck disable=SC1091
source "$ROOT/VERSION"
TAG="v${VERSION}"

echo "Running unit tests..."
swift test

# Always build a clean, credential-free bundle for public GitHub Releases.
env -u BRIDGE_URL -u BRIDGE_FALLBACKS -u BRIDGE_TOKEN "$ROOT/scripts/build-app.sh"

RELEASE_ZIP="$ROOT/build/NanitMac-${VERSION}.zip"
cp "$ROOT/build/NanitMac.zip" "$RELEASE_ZIP"

DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${TAG}/NanitMac-${VERSION}.zip"
MANIFEST_PATH="$ROOT/build/latest.json"

echo "Signing ${RELEASE_ZIP} with Ed25519..."
swift -e '
import CryptoKit
import Foundation

let args = CommandLine.arguments
let zipPath = args[1]
let keyPath = args[2]
let version = args[3]
let build = Int(args[4]) ?? 1
let downloadURL = args[5]
let notes = args[6]
let outPath = args[7]

let keyB64 = try String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
guard let keyRaw = Data(base64Encoded: keyB64) else {
    fputs("Invalid base64 key\n", stderr)
    exit(1)
}
let privKey = try Curve25519.Signing.PrivateKey(rawRepresentation: keyRaw)
let zipData = try Data(contentsOf: URL(fileURLWithPath: zipPath))
let sha256 = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
let sigB64 = try privKey.signature(for: zipData).base64EncodedString()

let iso = ISO8601DateFormatter()
iso.formatOptions = [.withInternetDateTime]

let payload: [String: Any] = [
    "version": version,
    "build": build,
    "download_url": downloadURL,
    "sha256": sha256,
    "signature": sigB64,
    "notes": notes,
    "min_macos": "14.0",
    "published_at": iso.string(from: Date()),
]

let json = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
try json.write(to: URL(fileURLWithPath: outPath))
print("Signed release \(version) (build \(build)) sha256=\(sha256)")
' "$RELEASE_ZIP" "$KEY_FILE" "$VERSION" "$BUILD" "$DOWNLOAD_URL" "$NOTES" "$MANIFEST_PATH"

echo "Publishing GitHub Release ${TAG} to ${REPO}..."
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release upload "$TAG" "$RELEASE_ZIP" "$MANIFEST_PATH" --clobber --repo "$REPO"
else
  gh release create "$TAG" "$RELEASE_ZIP" "$MANIFEST_PATH" \
    --repo "$REPO" \
    --title "Miara Nap Monitor ${TAG}" \
    --notes "$NOTES"
fi

echo "Published ${TAG}: ${DOWNLOAD_URL}"
