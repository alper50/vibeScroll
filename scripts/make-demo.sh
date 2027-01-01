#!/usr/bin/env bash
# Films the app's own interface with sample data and makes the README's
# animation, docs/images/demo.gif. Needs a Mac with a notch, and ffmpeg.
# Leave the mouse alone for the twenty seconds it films.
set -euo pipefail

cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift build
.build/debug/vibescroll film "$WORK/film"
swiftc -O scripts/make-demo.swift -o "$WORK/compose"
"$WORK/compose" "$WORK/film" "$WORK/demo"
ffmpeg -v error -y -framerate 50/3 -i "$WORK/demo/d%04d.png" -filter_complex \
  "scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=160:stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  docs/images/demo.gif
ls -lh docs/images/demo.gif
