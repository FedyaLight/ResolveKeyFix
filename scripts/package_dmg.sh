#!/usr/bin/env bash
# Requires dmgbuild 1.6.7 in the selected Python environment (or auto-installs in /tmp/rkf-dmg-venv).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build_app.sh --distribution
out="$PWD/build/release"
app="$out/ResolveKeyFix.app"
file=ResolveKeyFix-macOS-arm64.dmg
codesign -dv "$app" 2>&1 | grep '^Signature=adhoc$'
swift scripts/dmg_background.swift "$out/install.png"

PY="${PYTHON:-python3}"
if ! "$PY" -c "import dmgbuild" >/dev/null 2>&1; then
    VENV="/tmp/rkf-dmg-venv"
    if [ ! -x "$VENV/bin/python" ]; then
        python3 -m venv "$VENV"
        "$VENV/bin/pip" install -q "dmgbuild==1.6.7"
    fi
    PY="$VENV/bin/python"
fi

"$PY" - "$app" "$out/$file" "$out/install.png" <<'PY'
from pathlib import Path
import sys
import dmgbuild
app, output, art = sys.argv[1:]
temporary = Path(output).with_suffix(".partial.dmg")
temporary.unlink(missing_ok=True)
dmgbuild.build_dmg(str(temporary), "ResolveKeyFix", settings={
    "format": "UDZO",
    "files": [app],
    "symlinks": {"Applications": "/Applications"},
    "background": art,
    "window_rect": ((180, 130), (660, 458)),
    "icon_locations": {"ResolveKeyFix.app": (170, 201), "Applications": (490, 201)},
    "icon_size": 92,
    "text_size": 13,
    "default_view": "icon-view",
    "show_toolbar": False,
    "show_status_bar": False,
    "show_pathbar": False,
    "show_sidebar": False,
})
temporary.replace(output)
PY
cd "$out"
hdiutil verify "$file"
shasum -a 256 "$file" > "$file.sha256"
shasum -a 256 -c "$file.sha256"
