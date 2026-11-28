# MicSync Bridge — Privacy Policy

_Last updated: 2026-11-28_

MicSync Bridge ("the extension") is a companion to the MicSync macOS app. It
lets that app drive Google Meet's own mute, camera, reaction and leave buttons
when you press a key, a gamepad button, or the MicSync menu-bar item.

## What the extension does

- Injects a content script into `meet.google.com` pages only.
- Reads the labels (`aria-label`, `title`, tooltip) of Meet's own buttons to tell
  which one is "Turn off microphone", "Turn on camera", etc. It then clicks that
  button — the same click you would make yourself.
- Keeps a WebSocket connection to the MicSync app running on this computer
  (`ws://127.0.0.1:8895`), to receive commands and report their outcome.

## Data collection

**The extension collects no user data.** Nothing it reads or does is stored,
logged to disk, or transmitted off your device.

- Page content is read **locally and transiently** — only the control labels
  needed to find the right button in the current page. It is not retained and
  never sent anywhere.
- The extension has no analytics, no telemetry, no advertising, no third-party
  SDKs, and no remote code. All of its code ships inside the package.
- The only network traffic is to the MicSync app on the loopback interface
  (`127.0.0.1` / `localhost`). No internet requests are made.

Because no data is collected, the extension has nothing to sell or transfer;
it does not use data for creditworthiness or lending, and it does not use data
for any purpose unrelated to its single purpose.

## Permissions, and why each exists

| Permission | Why |
|---|---|
| `tabs` | Find the open Google Meet tab (`chrome.tabs.query` on `https://meet.google.com/*`), deliver the command to that tab, and bring it to the front when the app asks for it — including while you are in another app. No tab content is read through this API. |
| `*://meet.google.com/*` | Run the content script that operates Meet's own in-call buttons. It matches no other site. |
| `ws://localhost/*`, `ws://127.0.0.1/*` | Connect to the local MicSync app's WebSocket server. Loopback only. |

## Data you control

Remove the extension at any time from `chrome://extensions`; that deletes its
code and any state in your browser. The MicSync app stores its own settings on
your Mac, independently of the extension.

## Changes

If this policy changes, the updated version is published at this URL with a new
"last updated" date.

## Contact

Questions or concerns: open an issue at
<https://github.com/yurifrl/MicSync/issues>.
