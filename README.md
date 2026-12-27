# NanitMac (Miara nap monitor for Mac)

A native macOS notch / Dynamic Island companion for your Nanit camera, powered by Miara sleep status and your local `nanit-bridge`.

## How it works

- **Auto-opens on active naps:** Listens to `nanit-bridge`'s loopback API (`http://127.0.0.1:18492`) and appears in the MacBook notch (or as a top-center floating pill on external monitors) whenever a nap is active. When baby is awake, the notch stays clear and a quiet moon icon lives in the menu bar (`⌥⌘N` to watch live anytime).
- **Zero extra Nanit connections:** Connects to `nanit-bridge`'s shared `MediaRelay` over loopback WebRTC (`127.0.0.1`), so it never steals or drops the camera stream from Miara iOS.
- **Grows on motion or sound:** Muted by default with live audio waveform analysis. Sustained movement during an active nap expands the island in warm daylight amber (`#E0B160`) without unmuting (with a one-click collapse button that snoozes motion alerts for 3 minutes); sustained crying expands in clay (`#D8A28E`) with optional 5-second auto-unmute (off by default; toggle **Auto-unmute on crying** in the moon menu, plus a one-click **Stay muted** cancel button when enabled).
- **Moveable pinned mode:** Click **Pin** to detach the monitor into a floating Picture-in-Picture window you can drag anywhere on screen. Click **Unpin** to snap cleanly back into the notch.
- **Quiet auto-updates:** Checks GitHub Releases automatically on launch and every 4 hours, verifies downloads with Ed25519 + SHA-256 (`CryptoKit`), and installs quietly once no nap or manual watch is active (or on demand from the moon menu bar popover).

## Build, run & release

```sh
swift test
./scripts/build-app.sh
open build/NanitMac.app
```

To publish a signed GitHub Release (and auto-notarize when a `Developer ID Application` cert + `ASC_ISSUER_ID` or `NOTARY_KEYCHAIN_PROFILE` are present):

```sh
./scripts/publish-release.sh 1.0.4
```

To use a custom `nanit-bridge` loopback port, set `NANIT_LOCAL_PORT` (default `18492`).
