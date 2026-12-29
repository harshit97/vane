#!/usr/bin/env bash
# Build Resources/AppIcon.icns from a canonical 1024x1024 PNG (assets/icon.png).
# Usage: ./scripts/build-icns.sh [input.png] [output.icns]
set -euo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
INPUT="${1:-$REPO_DIR/assets/icon.png}"
OUTPUT="${2:-$REPO_DIR/Resources/AppIcon.icns}"

if [[ ! -f "$INPUT" ]]; then
  echo "error: input PNG not found at $INPUT" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"

render_size() {
  local px="$1"
  local name="$2"
  /usr/bin/sips -z "$px" "$px" "$INPUT" --out "$ICONSET/$name" >/dev/null
}

render_size 16   icon_16x16.png
render_size 32   icon_16x16@2x.png
render_size 32   icon_32x32.png
render_size 64   icon_32x32@2x.png
render_size 128  icon_128x128.png
render_size 256  icon_128x128@2x.png
render_size 256  icon_256x256.png
render_size 512  icon_256x256@2x.png
render_size 512  icon_512x512.png
render_size 1024 icon_512x512@2x.png

/usr/bin/iconutil -c icns "$ICONSET" -o "$OUTPUT"
echo "==> Built $OUTPUT from $INPUT ($(du -h "$OUTPUT" | awk '{print $1}'))"
