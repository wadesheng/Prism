#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT_DIR/Distribution/Artwork/PrismAppIcon.svg"
OUTPUT="$ROOT_DIR/Distribution/Prism.icns"

[[ -f "$SOURCE" ]] || {
  echo "missing app icon source: $SOURCE" >&2
  exit 1
}
command -v sips >/dev/null || {
  echo "sips is required" >&2
  exit 1
}
command -v qlmanage >/dev/null || {
  echo "qlmanage is required" >&2
  exit 1
}
command -v iconutil >/dev/null || {
  echo "iconutil is required" >&2
  exit 1
}

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/prism-app-icon.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT
ICONSET="$TEMP_DIR/Prism.iconset"
TEMP_OUTPUT="$TEMP_DIR/Prism.icns"
mkdir -p "$ICONSET"
qlmanage -t -s 1024 -o "$TEMP_DIR" "$SOURCE" >/dev/null
BASE_PNG="$TEMP_DIR/$(basename "$SOURCE").png"
[[ -f "$BASE_PNG" ]] || {
  echo "Quick Look did not render the app icon source" >&2
  exit 1
}

render() {
  local name="$1"
  local size="$2"
  sips -s format png -z "$size" "$size" "$BASE_PNG" \
    --out "$ICONSET/$name" >/dev/null
}

render icon_16x16.png 16
render icon_16x16@2x.png 32
render icon_32x32.png 32
render icon_32x32@2x.png 64
render icon_128x128.png 128
render icon_128x128@2x.png 256
render icon_256x256.png 256
render icon_256x256@2x.png 512
render icon_512x512.png 512
render icon_512x512@2x.png 1024

iconutil -c icns "$ICONSET" -o "$TEMP_OUTPUT"
mv "$TEMP_OUTPUT" "$OUTPUT"
chmod 0644 "$OUTPUT"
echo "generated app icon: $OUTPUT"
