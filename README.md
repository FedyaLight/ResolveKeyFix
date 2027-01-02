<div align="center">

<img src="docs/assets/icon.png" width="94" alt="ResolveKeyFix app icon">

# ResolveKeyFix

**Edit with your usual DaVinci Resolve shortcuts. Type in your own language.**

An ultra-lightweight macOS utility written in [Blood](https://blood-lang.org/) + C11 that switches keyboard layouts automatically as you move between the timeline and text fields in DaVinci Resolve.

<a href="https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-arm64.dmg"><img src="docs/assets/download-en.svg" width="254" alt="Download ResolveKeyFix for macOS"></a>

macOS 15+ · Apple Silicon (`arm64`) · ~5.8 MB RAM · [Release notes and SHA-256](https://github.com/FedyaLight/ResolveKeyFix/releases/latest)

<img src="docs/assets/keyboard-en-de.gif" width="820" alt="L starts playback on the English layout. The title field switches to German for Alpenglühen. Back on the timeline, the layout returns to English and B activates Blade mode.">

[Installation](#installation) · [Architecture](#architecture) · [Settings & Diagnostics](#settings--diagnostics) · [Privacy](#privacy) · [Build](#build-from-source)

</div>

## How it works

Press <kbd>L</kbd> to play, click a title and type, then return to the timeline and press <kbd>B</kbd> for Blade mode. ResolveKeyFix handles layout switching automatically:

- **Timeline and tools** use your shortcut layout. Your Resolve keyboard preset stays intact.
- **Editable text fields** use your last typing layout. Change it in a title or in another app and ResolveKeyFix remembers that exact input source, even across variants of the same language.
- **Cmd / Ctrl shortcuts inside text fields** temporarily switch to the shortcut layout while held (skipping Control when macOS uses it for layout switching).
- **Leaving Resolve** restores your typing layout by default.

## Installation

1. Download [ResolveKeyFix-macOS-arm64.dmg](https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-arm64.dmg) and its [SHA-256 file](https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-arm64.dmg.sha256) into Downloads, then verify:

   ```sh
   cd ~/Downloads && shasum -a 256 -c ResolveKeyFix-macOS-arm64.dmg.sha256
   ```

2. Open the DMG and drag **ResolveKeyFix** to **Applications**. Eject the image.
3. Launch **ResolveKeyFix** from Applications, enable **Run in background**, and allow **ResolveKeyFix** under **System Settings → Privacy & Security → Accessibility**. Close the window — the UI unloads (`0 MB`) while the background daemon keeps running.

### If macOS blocks the app

This release is ad-hoc signed without Developer ID or Apple notarization. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445) for **Open Anyway**. For a checksum-verified copy from this repository, you can also clear quarantine:

```sh
sudo xattr -dr com.apple.quarantine "/Applications/ResolveKeyFix.app"
open "/Applications/ResolveKeyFix.app"
```

## Architecture

A single native Apple Silicon (`arm64`) app bundle (`/Applications/ResolveKeyFix.app`, `~1.6 MB`) with two modes:

- **Background daemon (`ResolveKeyFix --daemon`)** — managed by `launchd` (`~/Library/LaunchAgents/com.fedaefimov.ResolveKeyFix.plist`). Never initializes AppKit UI, WindowServer surfaces, or a menu bar icon; uses **~5.8 MB** physical memory and **0.0% CPU** when DaVinci Resolve is not frontmost:
  - **Blood state machine (`core.blood`)** — handles all focus/layout transitions, manual overrides, echo suppression, and Qt5 Accessibility classification.
  - **Minimal C11 macOS bridge (`native/resolvekeyfix_mac.c`)** — connects directly to `Carbon` (`TIS*`), `ApplicationServices` (`AXObserver` / `AXUIElement`), `CoreGraphics` (listen-only `CGEventTap` active **only while DaVinci Resolve is frontmost**), `CoreFoundation` (`CFNotificationCenter`, `CFPreferences`), and `NSWorkspace` notifications.
- **Settings & Diagnostics GUI (`ResolveKeyFix.app`)** — built with Blood's native `pkg/ui`. Appears in the Dock only while the window is open; closing the window unloads the GUI completely (`0 MB`) while the background service keeps running.

## Settings & Diagnostics

| Tab | Controls |
| --- | --- |
| **Settings** | **Run in background** (installs/starts or stops/removes the `LaunchAgent`), **Shortcut layout for Cmd / Ctrl in text fields**, **Restore typing layout on leave**, and **Shortcut layout** (`Automatic` or any enabled ASCII-capable layout). Changes apply immediately without restarting the daemon. |
| **Diagnostics** | Live Accessibility status, DaVinci Resolve state, active mode, Current / Typing / Shortcut layouts, focused Qt5 Accessibility role & settable flags (`TEXT` / `NON-TEXT`), and an opt-in in-memory **Event Log** (up to 100 events) with **Copy** and **Clear**. |

## Privacy

Accessibility allows ResolveKeyFix to identify editable controls. While enabled with DaVinci Resolve in front, it observes modifiers, key codes, and mouse releases via a listen-only event tap to recheck focus. It checks control roles and whether text properties are settable — it never reads field contents or records typed characters.

The daemon runs 100% locally with no network requests or telemetry. **Diagnostics → Record events** is off by default; turning it off or stopping the service clears the in-memory buffer immediately.

## Build from source

Requires [Blood 0.0.30+](https://blood-lang.org/) and macOS 15+ (Apple Silicon):

```sh
./scripts/build_app.sh --install
open /Applications/ResolveKeyFix.app
```

See [docs/build.md](docs/build.md) for distribution and DMG packaging instructions.

## License

Copyright © 2027 FedyaLight. Licensed under [GNU GPL version 3 only](LICENSE) (`GPL-3.0-only`). ResolveKeyFix is an independent project unaffiliated with Blackmagic Design.
