# MicSync

Menu-bar app that keeps your microphone state in sync across **Google Meet (Chrome)** and **Slack (desktop app)**. Toggle once, both follow. It detects live sessions, shows the state in the menu bar, and enforces one desired state everywhere.

> Status bar shows 🎙 live / 🔇 muted / ❔ unknown. Left-click toggles; right-click (or option-click) opens the menu.

## What it does

- **Session detection** — event-driven, zero polling between triggers:
  - **Google Meet** — via the MicSync Bridge extension (`micsync-chrome-extension/`); it connects to the app's local WebSocket server (`ws://127.0.0.1:8895/ws`) and drives the Meet tab directly. Install it once in Chrome — see [Chrome extension](#chrome-extension).
  - **Slack** — live huddle in the desktop app; reads/presses the mic button through the Accessibility tree.
- **Sync engine** — holds ONE desired state and enforces it on every live session; if an app drifts (self-mute, page reload), the next tick corrects it.
- **Push-to-talk** — hold shortcut/gamepad button to go live; release always ends muted.
- **HUD popup** — brief Hammerspoon-style overlay on every state change (optional).
- **Gamepad support** — 8BitDo pads etc. drive the same actions directly, read straight from the pad's HID stream (`IOHIDManager`) rather than through `GCController`: macOS maps a D-Input gamepad onto a synthetic Xbox profile that forwards only three of this pad's twenty buttons, so the whole pad is read instead. Each action takes one pad button, set in the same Settings → Shortcuts box as its keyboard shortcut (click the box, then press a key or a pad button — the row shows both, `⌘4 · P5`, and ✕ clears them). Defaults: A=toggle, B=push-to-talk (hold), X=mute, Y=unmute; buttons the app has no name for show as `P<usage>`. Only buttons and the d-pad are shortcuts — sticks and analog triggers are not. Works while another app is frontmost — no need to raise MicSync.

## Shortcuts

All five (toggle, mute, unmute, push-to-talk, switch target) are recorded in Settings → Shortcuts with the standard "click, then press the combo" recorder. Unassigned shortcuts stay inert. Bare numpad digits (0–9) are valid shortcuts — once recorded, the digit is consumed system-wide and never reaches the frontmost app.

[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) is vendored at `vendor/KeyboardShortcuts` (3.1.0) rather than fetched: the recorder's event monitor is patched (`RecorderCocoa.swift`) to accept bare numpad digits and to never swallow mouse-ups, so the clear (✕) button works while recording. Don't swap it back to the remote package without a release that fixes both.

## Phone control (LAN remote)

Enable Settings → *Remote control* to open a token-gated listener on `0.0.0.0:8896` (`RemoteListener.swift`, advertised via Bonjour as `_micsync._tcp`). It feeds the **same trigger engine** the shortcuts use — a phone command mutes Meet, Slack, and any other live session exactly like a keypress. The Settings pane shows a pairing QR: `http://<hostname>.local:8896/#<token>`.

- Endpoints: `GET /status`, `GET /mute|/unmute|/toggle` (409 on no-op), `GET /ptt/1|/ptt/0`; every request needs the token (`Authorization: Bearer` or `?token=`, else 403).
- `WS /ws?token=…` pushes the `/status` frame on connect and after every engine change (no polling).
- Pair once from the phone (QR or paste the URL); the token persists in `defaults` (`remoteEnabled`, `remoteToken`) until regenerated in Settings.

## Chrome extension

The Meet half needs the **MicSync Bridge** extension installed once in Chrome.
Settings ▸ *Chrome Extension* has both install buttons.

| Route | How |
|---|---|
| Chrome Web Store | <https://chromewebstore.google.com/detail/pfecpbaocofllejacmafjojleinmbmad> — the item is submitted, so this ID is final, but the page 404s until Google's review passes |
| GitHub ZIP | `micsync-chrome-extension-<version>.zip` from an [`extension-v*` release](https://github.com/yurifrl/MicSync/releases?q=extension-v&expanded=true) — unzip, then `chrome://extensions` ▸ Developer mode ▸ **Load unpacked** |
| From source | *Load unpacked* → `micsync-chrome-extension/` in this repo; what development uses |

The extension talks to `ws://127.0.0.1:8895/ws` and nothing else, and reconnects
on its own after a Chrome restart. Its privacy policy is [`PRIVACY.md`](PRIVACY.md).

## Requirements

- macOS 13+
- Accessibility permission (Slack huddle control)
- The MicSync Bridge extension installed once in Chrome — store, GitHub ZIP, or *Load unpacked* ([details](#chrome-extension))

## Build

```sh
xcodegen generate
xcodebuild build -project MicSync.xcodeproj -scheme MicSync -configuration Release
```

The Chrome extension has its own tasks: `task ext:check` validates it, `task ext:zip`
builds the ZIP the Chrome Web Store accepts, and `task ext:crx` a signed CRX for
policy installs (see `micsync-chrome-extension/README.md`). Its privacy policy —
the URL the store listing requires — is [`PRIVACY.md`](PRIVACY.md).

## Release

Push a `v*` tag — GitHub Actions builds, Developer-ID-signs, notarizes, staples, wraps a DMG, and publishes the release. Configure repo **variable** `DEVELOPER_ID_APPLICATION` and **secrets** `MACOS_SIGNING_P12_BASE64`, `MACOS_SIGNING_P12_PASSWORD`, `ASC_API_KEY_P8_BASE64`, `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`.

Push an `extension-v*` tag (e.g. `extension-v0.1.0`, must match `micsync-chrome-extension/manifest.json`'s `version`) — GitHub Actions runs `task ext:zip` and attaches that store-ready ZIP plus SHA-256 checksums to a GitHub Release.
