#!/bin/sh
# Local ad-hoc direct distribution. No Developer ID or notarization is implied.
set -eu
cd "$(dirname "$0")/.."
app=build/macos/Build/Products/Release/BeatPeck.app
helpers="$app/Contents/Helpers"
resources="$app/Contents/Resources"
test -s "$HOME/.beatpeck-signing/mac-update.key" || {
  echo 'Missing Mac release key. Restore it from backup before signing.' >&2
  exit 1
}
tmp=$(mktemp -d "$PWD/build/signing.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$helpers" "$resources"
swiftc -DSIGNER macos/updater/main.swift -o "$tmp/sign"
"$tmp/sign" init > "$tmp/public"
base64 -D < "$tmp/public" > "$resources/UpdateKey"
test "$(wc -c < "$resources/UpdateKey")" -eq 32
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos12.0" macos/updater/main.swift -o "$tmp/$arch"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$helpers/BeatPeckUpdater"
if [ -n "${BEATPECK_FFMPEG_PATH:-}" ]; then
  install -m755 "$BEATPECK_FFMPEG_PATH" "$helpers/ffmpeg"
fi
if [ -n "${BEATPECK_FFMPEG_NOTICES:-}" ]; then
  ditto "$BEATPECK_FFMPEG_NOTICES" "$resources/FFmpeg"
fi
test -s "$resources/FFmpeg/README.txt"
for f in "$helpers/BeatPeckUpdater" "$helpers/ffmpeg" "$app"/Contents/Frameworks/*; do
  codesign --force --sign - "$f"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
