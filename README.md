<div align="center">

<img src="docs/assets/icon.png" width="94" alt="ResolveKeyFix app icon">

# ResolveKeyFix

**Edit with your usual DaVinci Resolve shortcuts. Type in your own language.**

A free macOS menu bar app that switches keyboard layouts as you move between the timeline and text fields.

<a href="https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-universal.dmg"><img src="docs/assets/download-en.svg" width="254" alt="Download ResolveKeyFix for macOS"></a>

macOS 13+ · Apple Silicon & Intel · [Release notes and SHA-256](https://github.com/FedyaLight/ResolveKeyFix/releases/latest)

<img src="docs/assets/keyboard-en-de.gif" width="820" alt="L starts playback on the English layout. The title field switches to German for Alpenglühen. Back on the timeline, the layout returns to English and B activates Blade mode.">

[Installation](#installation) · [Settings](#settings) · [Compatibility](#compatibility) · [Privacy](#privacy) · [Build](#build-from-source)

</div>

## How it works

Press <kbd>L</kbd> to play, click a title and type, then return to the timeline and press <kbd>B</kbd> for Blade mode. ResolveKeyFix handles the layout changes shown in the illustration above.

- **Timeline and tools** use your shortcut layout. Your Resolve keyboard preset stays intact.
- **Editable fields** use your last typing layout. Change it in a title or in another app and ResolveKeyFix remembers that exact input source, even if you have several variants of one language.
- **Leaving Resolve** restores the typing layout by default. No Resolve plugin or external scripting setup is required.

## Installation

1. Download the [universal DMG](https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-universal.dmg) and its [SHA-256 file](https://github.com/FedyaLight/ResolveKeyFix/releases/latest/download/ResolveKeyFix-macOS-universal.dmg.sha256) into Downloads. Check the image in Terminal.

   ```sh
   cd ~/Downloads && shasum -a 256 -c ResolveKeyFix-macOS-universal.dmg.sha256
   ```

2. After you see `OK`, open the DMG and drag **ResolveKeyFix** to **Applications**. Eject the image.
3. Launch the app from Applications. Look for the keyboard icon in the menu bar. Allow **ResolveKeyFix** under **System Settings → Privacy & Security → Accessibility**. If you update the app, macOS may ask you to grant access again.

### If macOS blocks the app

This release is ad-hoc signed. It has no Developer ID signature or Apple notarization. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445) for the **Open Anyway** option.

If macOS reports the app as damaged, first verify the image as above. **Only for a verified copy you trust from this repository**, the following commands remove the quarantine flag from this app and launch it. This bypasses the quarantine check for this copy. Stop if the checksum fails or macOS reports malware.

```sh
sudo xattr -dr com.apple.quarantine "/Applications/ResolveKeyFix.app"
open "/Applications/ResolveKeyFix.app"
```

## Settings

| Menu item | What it does |
| --- | --- |
| **Shortcut Layout → Automatic** | Prefers an enabled English layout, then the first ASCII-capable source. Pick a specific layout to match your keyboard preset. |
| **Use shortcut layout for ⌘ and ⌃ in text fields** | Switches temporarily while you hold a modifier. Control is skipped when macOS reports a layout switch using it. Turn this off if it interrupts composition. |
| **Restore typing layout when leaving Resolve** | Keeps the last layout you selected for typing when you switch apps. |
| **Launch at Login** | Starts the menu bar app automatically. Optional. |

## Compatibility

The app targets macOS 13 and later. Your version of Resolve may require a newer system. Typing layouts come from macOS independently of the interface language.

| Setup | Evidence |
| --- | --- |
| Apple Silicon · Resolve Studio 21.2.2 | Development setup. Timeline focus and layout switching observed on a Mac. |
| Other layouts, same-language variants and input modes | Simulated transitions with 236 layout IDs and 48 input mode IDs. These checks cover state changes, not live typing. |
| Intel Macs, Resolve Free, third-party editors and composition-based IMEs | Real-world reports welcome. |

Some custom fields may expose incomplete Accessibility information. Select your typing layout manually there. The override lasts until focus changes or you press <kbd>Esc</kbd>. If no ASCII-capable source is enabled, switching pauses.

[Report a layout or focus issue](https://github.com/FedyaLight/ResolveKeyFix/issues/new?template=layout.yml) · [Share a working setup](https://github.com/FedyaLight/ResolveKeyFix/issues/new?template=compatibility.yml)

## Privacy

Accessibility lets ResolveKeyFix identify editable controls. While enabled with Resolve in front, it observes modifiers, key codes and mouse releases to recheck focus. It checks control roles and whether text properties can be edited. It never reads field contents or records typed characters.

The app observes macOS input-source changes across apps to keep track of your typing choice. It runs locally, with no network requests or telemetry. **Focus Diagnostics → Record events in memory** is off by default. It retains up to 100 recent events, including layout names and control roles. Turning it off or quitting clears the buffer. Review any copied entries before sharing.

## Build from source

Use a Swift 6 toolchain on macOS. The app has no third-party runtime dependencies.

```sh
swift test
./scripts/build_app.sh
open build/ResolveKeyFix.app
```

The build script uses a local Apple Development identity when available. See [Building and packaging](docs/build.md) for the universal release, checks and artwork.

## License

Copyright © 2027 FedyaLight. Licensed under [GNU GPL version 3 only](LICENSE) (`GPL-3.0-only`). ResolveKeyFix is an independent project unaffiliated with Blackmagic Design.
