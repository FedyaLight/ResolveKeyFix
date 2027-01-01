#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ResolveKeyFix"
BUILD_DIR="$ROOT_DIR/build"
INSTALL_PATH="/Applications/$APP_NAME.app"
cd "$ROOT_DIR"

build_args=(-c release)
case "${1:-}" in
    --distribution)
        BUILD_DIR="$BUILD_DIR/release"
        build_args+=(--scratch-path .build/public --arch arm64 --arch x86_64)
        ;;
    --install|"") ;;
    *) echo "Use --install, --distribution or no argument." >&2; exit 2 ;;
esac
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

echo "==> Building $APP_NAME (release)..."
swift build "${build_args[@]}"
BIN_PATH="$(swift build "${build_args[@]}" --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
for localization in "$ROOT_DIR"/Resources/*.lproj; do
    plutil -lint "$localization/Localizable.strings"
    cp -R "$localization" "$APP_BUNDLE/Contents/Resources/"
done
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cp "$ROOT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE.txt"
# Never include a developer's personal signing identity in a public release.
SIGN_IDENTITY=""
if [[ "${1:-}" == "--distribution" ]]; then
    # Strip debug symbols and local build paths before re-signing.
    xcrun strip -S -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    architectures="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME")"
    for arch in arm64 x86_64; do
        if [[ " $architectures " != *" $arch "* ]]; then
            echo "Missing architecture: $arch" >&2
            exit 1
        fi
    done
else
    # Keep local Accessibility permissions stable across rebuilds when possible.
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ && !/CSSMERR_/ { print $2; exit }' || true)"
fi
if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "==> Code signing with local Apple Development identity..."
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    echo "==> Code signing ad-hoc (-)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    echo "==> Installing to $INSTALL_PATH..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.3
    rm -rf "$INSTALL_PATH"
    ditto "$APP_BUNDLE" "$INSTALL_PATH"
    echo "==> Installed: $INSTALL_PATH"
fi

echo "==> Done: $APP_BUNDLE"
