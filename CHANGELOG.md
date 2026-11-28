# Changelog

## 2026-11-28 Chrome Extension Install Path

### Added
- Settings ▸ *Chrome Extension* installs the bridge: one button opens the store listing, one link downloads the ZIP from the repo's `extension-v*` releases
- The "extension required" HUD hint points at that section instead of a `chrome://extensions` recipe

## 2026-11-28 Chrome Web Store Listing

### Added
- `PRIVACY.md` states what the extension touches and what it never leaves the machine — the URL the store listing requires, linked from the README
- The store accepts only the raw file for that URL: its link check rejects `github.com/…/blob/…` pages, so the listing and docs point at `raw.githubusercontent.com`

## 2026-11-28 Chrome Extension Packaging

### Added
- `task ext:zip` packages the extension as a ZIP with `manifest.json` at its root — the only form the Chrome Web Store accepts
- `task ext:crx` packs a signed CRX3 into `build/extension/` for policy or self-hosted installs, reusing a stored key so the extension ID stays the same across builds
- `task ext:check` validates the extension's manifest and script syntax

### Fixed
- The extension release workflow now packages with `task ext:zip` instead of its own `zip` call, whose ZIP nested every file under a folder — the Chrome Web Store rejects an archive without `manifest.json` at its root

## 2026-11-28 Gamepad Buttons as Rebindable Shortcuts

### Added
- Each action has one recorder in Settings → Shortcuts: click it and press a keyboard shortcut or a gamepad button; the row holds one of each side by side (`⌘4 · P5`), a second click cancels, and ✕ clears both
- Settings reports the connected pad, so a controller in the wrong mode is visible instead of silently ignored

### Fixed
- Every button on the pad now works: macOS exposes a D-Input gamepad as a synthetic Xbox pad that forwards only three of its twenty buttons and drops B/X/Y and the rest, so presses are read from the pad's HID stream instead of `GCController`; buttons the app has no name for show as `P<usage>`
- Gamepad input works while MicSync is not frontmost (macOS 11.3+ withholds controller input from background apps unless asked); a held push-to-talk button no longer leaves the mic live when the pad disconnects
- Two connected pads no longer fight over a stale single-pad state; each button press reaches the engine exactly once

## 2026-10-26 Pairing URL Copy Button and LAN Hostname Fix

### Fixed
- Pairing URL in settings can be copied with a single click
- Phone pairing over LAN works on hosts whose machine name contains characters that are invalid in DNS hostnames
- Browser-based pairing clients get correct CORS answers so the pairing page loads instead of failing preflight

## 2026-10-26 Mute Commands No Longer Hit Other Participants

### Fixed
- Mic and camera commands in Google Meet now target only your own control in the bottom bar; pressing mute could previously hit a participant tile or panel row whose label matched first in the DOM
- Self-control lookup ignores labels inherited from nested elements, so participant tiles can no longer impersonate the mic button
- Status reads (mute state in the menu) use the same self-control selection, keeping reported state correct when tiles or rows are visible
