# SonosBar

A lightweight, native macOS menu bar app for controlling Sonos speaker grouping via drag-and-drop, per-speaker volume, and home theater TV audio settings over your local network.

Built in pure Swift with zero external dependencies, designed to sit seamlessly alongside the macOS Sound and Wi-Fi menu bar extras.

🌐 **[sonosbar.com](https://sonosbar.com/)** · 📦 **[Download Latest DMG](https://github.com/ddinch/sonosbar/releases/latest/download/SonosBar.dmg)**

<p align="center">
  <img src="docs/sonosbar-dark.png" alt="SonosBar Dark Mode" width="360" />
  <img src="docs/sonosbar-light.png" alt="SonosBar Light Mode" width="360" />
</p>

## Download & Install

1. Download **[SonosBar.dmg](https://github.com/ddinch/sonosbar/releases/latest/download/SonosBar.dmg)** (Universal binary for Apple Silicon & Intel, macOS 15.0+).
2. Open the DMG and drag **SonosBar** into **Applications**.
3. Launch **SonosBar** from Applications.

> **First launch note:** SonosBar is currently ad-hoc signed (not notarized with an Apple Developer ID). If macOS warns that the app is from an unidentified developer, open **System Settings → Privacy & Security** and click **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/SonosBar.app`.

## Features

- **Drag-and-drop grouping & ungrouping** — Drag any room by its icon or name onto another room/group to join it. Dragging a grouped speaker reveals a **Drop Here to Ungroup** zone at the bottom, or right-click any room for quick `Group With ▸`, `Ungroup`, and `Mute` actions.
- **Per-speaker volume & mute** — Native macOS sliders with smooth throttled UPnP updates and inline mute toggles.
- **TV Audio controls (Speech Enhancement & Night Sound)** — Whenever a Sonos home theater speaker is playing TV Audio, **Speech** (Speech Enhancement) and **Night** (Night Sound) toggles appear right on the TV Audio row and in the room's right-click menu.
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
