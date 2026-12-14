# SonosBar

A lightweight, native macOS menu bar app for controlling Sonos speaker grouping via drag-and-drop, per-speaker volume, and home theater TV audio settings over your local network.

Built in pure Swift with zero external dependencies, designed to sit seamlessly alongside the macOS Sound and Wi-Fi menu bar extras.

[Try the interactive demo](https://sonosbar.com/) · [Download for Mac](https://sonosbar.com/download) · [GitHub release](https://github.com/ddinch/sonosbar/releases/latest)

<p align="center">
  <img src="docs/sonosbar-dark.png" alt="SonosBar Dark Mode" width="360" />
  <img src="docs/sonosbar-light.png" alt="SonosBar Light Mode" width="360" />
</p>

## Download & Install

1. Download **[SonosBar.dmg](https://sonosbar.com/download)** for Apple silicon and Intel Macs running macOS 15 or later.
2. Open the DMG and drag **SonosBar** into **Applications**.
3. Launch **SonosBar** from Applications. Allow Local Network access to find your speakers.

The published app and disk image are signed with Developer ID and notarized by Apple. The [release notes](https://github.com/ddinch/sonosbar/releases/latest) include the SHA-256 checksum.

## Features

- **Drag-and-drop grouping & ungrouping** — Drag any room by its icon or name onto another room/group to join it. Dragging a grouped speaker reveals a **Drop Here to Ungroup** zone at the bottom, or right-click any room for quick `Group With ▸`, `Ungroup`, and `Mute` actions.
- **Per-speaker volume & mute** — Native macOS sliders with smooth throttled UPnP updates and inline mute toggles.
- **TV Audio controls (Speech Enhancement & Night Sound)** — Whenever a Sonos home theater speaker is playing TV Audio, **Speech** (Speech Enhancement) and **Night** (Night Sound) toggles appear right on the TV Audio row and in the room's right-click menu.
- **Built-in self-updater** — Quietly checks GitHub Releases and includes a **Check for Updates…** row in the menu that downloads, SHA-256 verifies, replaces `SonosBar.app`, and relaunches automatically.
- **Playback controls** — Play/pause, skip tracks, and see what's currently playing (including TV Audio and bonded Sub badges).
- **Native macOS menu panel** — Native `NSMenu` Liquid Glass surface with smooth top-pinned height transitions when grouping or ungrouping speakers.
- **Zero dependencies, local-only** — Discovers and controls speakers directly over your LAN via SSDP, Bonjour (`_sonos._tcp`), and Sonos UPnP/SOAP. No cloud accounts, API keys, or helper daemons required.

## Requirements

- macOS 15.0 or later (with Liquid Glass support on macOS 26+)
- Sonos speakers on the same local Wi-Fi network
- Xcode / Swift 6.0+ toolchain (only if building from source)

## Build from Source

```bash
git clone https://github.com/ddinch/sonosbar.git
cd sonosbar
./Scripts/build-app.sh
open build/SonosBar.app
```

To build a universal release DMG (requires [`uv`](https://docs.astral.sh/uv/)):

```bash
./Scripts/build-dmg.sh
```

Local builds default to ad hoc signing. For distribution, set `SIGN_IDENTITY` to your Developer ID Application identity and `NOTARY_PROFILE` to a saved notarytool Keychain profile. The packaging script signs the app and disk image, submits both for notarization, and staples their tickets.

## Website

The Cloudflare Worker serves the static files in `site/`. The in-browser demo runs entirely on sample data. Use Node 22 or later to test and preview it locally.

```bash
node --test Tests/Website/*.test.mjs
npx wrangler@4.173.1 dev --infer-origin-from-routes=false
```

After publishing a release on GitHub, run `./Scripts/deploy-site.sh` on a Mac with GitHub CLI and Wrangler access. It checks the latest DMG against GitHub’s SHA-256 digest, validates notarization, runs the web tests, and deploys the site and installer to Cloudflare. Pass `--dry-run` to check the bundle without publishing. The local preview links to GitHub when there’s no staged installer.

## Useful CLI Flags

- **Demo mode** (test grouping, TV audio toggles, and UI with sample speakers without touching your real Sonos system):
  ```bash
  ./build/SonosBar.app/Contents/MacOS/SonosBar --demo
  ```
- **Probe speakers** (verify local network discovery and TV audio EQ status from the terminal):
  ```bash
  ./build/SonosBar.app/Contents/MacOS/SonosBar --probe
  ```
- **Run tests:**
  ```bash
  swift test
  ```

## Keyboard Shortcuts

- `⌘R` — Refresh speakers
- `⌘Q` — Quit SonosBar
- `Esc` — Close menu

## License

MIT — see [LICENSE](LICENSE).
