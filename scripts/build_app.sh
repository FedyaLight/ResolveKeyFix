#!/bin/zsh
set -euo pipefail

export PATH="$HOME/.blood/bin:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ResolveKeyFix"
BUNDLE_ID="com.fedaefimov.ResolveKeyFix"
BUILD_DIR="${ROOT}/build"
INSTALL_PATH="/Applications/${APP_NAME}.app"
SIGN_ID="${RESOLVEKEYFIX_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ && !/REVOKED/ && !/CSSMERR_/ {print $2; exit}' || true)}"

INSTALL_FLAG=0
DIST_FLAG=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL_FLAG=1 ;;
        --distribution) DIST_FLAG=1 ;;
        *) echo "Usage: $0 [--install] [--distribution]" >&2; exit 2 ;;
    esac
done

if [ "$DIST_FLAG" -eq 1 ]; then
    OUT_DIR="${BUILD_DIR}/release"
else
    OUT_DIR="${BUILD_DIR}"
fi
APP_BUNDLE="${OUT_DIR}/${APP_NAME}.app"

cd "$ROOT"
mkdir -p "$OUT_DIR"

echo "1/4 Checking, testing, and linting Blood sources..."
blood check
blood test
blood lint

echo "2/4 Compiling LTO-optimized arm64 binary..."
blood build --release --opt s --lto thin -o "${OUT_DIR}/${APP_NAME}"
if [ "$DIST_FLAG" -eq 1 ]; then
    xcrun strip -S -x "${OUT_DIR}/${APP_NAME}" 2>/dev/null || true
else
    strip -x "${OUT_DIR}/${APP_NAME}" 2>/dev/null || true
fi

echo "3/4 Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${OUT_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [ -f "${ROOT}/Resources/AppIcon.icns" ]; then
    cp "${ROOT}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi
if [ -f "${ROOT}/LICENSE" ]; then
    cp "${ROOT}/LICENSE" "${APP_BUNDLE}/Contents/Resources/LICENSE.txt"
fi

echo "4/4 Signing ${APP_BUNDLE}..."
if [ "$DIST_FLAG" -eq 0 ] && [ -n "${SIGN_ID}" ]; then
    codesign --force --deep --sign "${SIGN_ID}" "${APP_BUNDLE}"
else
    codesign --force --deep --sign - "${APP_BUNDLE}"
fi
codesign --verify --deep --strict --verbose "${APP_BUNDLE}"

if [ "$INSTALL_FLAG" -eq 1 ]; then
    echo "Installing to ${INSTALL_PATH}..."
    UID_NUM="$(id -u)"
    launchctl bootout "gui/${UID_NUM}/${BUNDLE_ID}" 2>/dev/null || true
    pkill -x "${APP_NAME}" 2>/dev/null || true
    sleep 0.3
    rm -rf "${INSTALL_PATH}"
    ditto "${APP_BUNDLE}" "${INSTALL_PATH}"
    if [ -f "$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist" ]; then
        launchctl enable "gui/${UID_NUM}/${BUNDLE_ID}" 2>/dev/null || true
        launchctl bootstrap "gui/${UID_NUM}" "$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist" 2>/dev/null || true
    fi
    echo "Installed: ${INSTALL_PATH}"
fi

ls -lh "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
echo "Done: ${APP_BUNDLE}"
