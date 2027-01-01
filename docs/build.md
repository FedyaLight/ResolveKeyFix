# Building ResolveKeyFix

Use macOS, Xcode with Swift 6 and the macOS SDK. The app builds from this repository without fetching Swift packages. Run commands from the repository root.

## Local build

```sh
swift test
./scripts/build_app.sh
open build/ResolveKeyFix.app
```

Quit any running copy before starting another build. The app has a single-instance guard. If you have an Apple Development signing identity, the script uses it to help preserve Accessibility access across local builds. Otherwise it signs ad hoc. Pass `--install` only to replace your copy in Applications.

## Distribution

```sh
./scripts/build_app.sh --distribution
```

This builds both architectures, strips debug paths, bundles the localization resources and GPL text, and signs ad hoc. The script checks the CPU slices and signature. It never uses a personal signing identity for this build.

The DMG packager needs Python 3 and dmgbuild. The installed app needs neither.

```sh
python3 -m venv build/dmg-venv
build/dmg-venv/bin/python -m pip install dmgbuild==1.6.7
PYTHON="$PWD/build/dmg-venv/bin/python" ./scripts/package_dmg.sh
```

The verified DMG and its SHA-256 sidecar are under `build/release/`. Keep both files together. For a public release, tag the exact source used to build the app and publish the source alongside the DMG.

## Quick manual check

With Accessibility enabled, pick two different input sources for typing and shortcuts.

1. Select the typing source in a different app. Switch to Resolve and click the timeline. Check the shortcut badge and press J, K or L on a test timeline.
2. Click an editable title or search field. Check the typing badge, type a few characters and try Command-A. Confirm the previous source returns on release.
3. Change the typing layout manually. Visit the timeline, another field and another app. Check that the last manual choice follows you.
4. Pause and resume the utility. Enable diagnostic events, then disable them. The list should clear.

For reports, include the Resolve edition, macOS version, exact input source names and the focused control. Avoid sharing private project information.

## Artwork

`./scripts/demo.sh` renders the illustrated walkthrough with AppKit and FFmpeg. It uses no project footage. To regenerate the application and README icons, use a fresh iconset directory.

```sh
swift scripts/make_icon.swift build/logo.iconset
iconutil -c icns build/logo.iconset -o Resources/AppIcon.icns
cp build/logo.iconset/icon_128x128@2x.png docs/assets/icon.png
```
