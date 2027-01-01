#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/frames docs/assets
swift scripts/demo.swift build/frames
ffmpeg -v error -y -framerate 15 -i build/frames/%03d.png \
    -filter_complex 'split[art][pal];[pal]palettegen=stats_mode=full[p];[art][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle' \
    -loop 0 docs/assets/keyboard-en-de.gif
