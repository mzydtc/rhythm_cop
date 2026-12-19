#!/bin/sh
set -eu

if [ "${1:-}" = --help ] || [ "${1:-}" = -h ] || [ "$#" -gt 1 ]; then
  printf '用法: sh tools/package-macos.sh [输出目录]\n'
  if [ "$#" -gt 1 ]; then exit 2; fi
  exit 0
fi

if [ "$(uname -s)" != Darwin ]; then
  echo '错误：请在 Mac 上生成 DMG。' >&2
  exit 1
fi

repo_root=$(cd "$(dirname "$0")/.." && pwd)
app="$repo_root/build/macos/Build/Products/Release/BeatPeck.app"
for binary in "$app/Contents/Helpers/BeatPeckUpdater" "$app/Contents/Helpers/ffmpeg" \
  "$app/Contents/MacOS/BeatPeck" \
  "$app/Contents/Frameworks/libaudio_core.dylib" \
  "$app/Contents/Frameworks/App.framework/App" \
  "$app/Contents/Frameworks/FlutterMacOS.framework/FlutterMacOS"; do
  if ! xcrun lipo "$binary" -verify_arch arm64 x86_64; then
    printf '错误：%s 缺少 arm64 或 x86_64。请先构建 Universal Release。\n' "$binary" >&2
    exit 1
  fi
done

output=${1:-"$repo_root/build/distribution"}
mkdir -p "$output"
output=$(cd "$output" && pwd)
case "$output/" in
  "$app/"*) echo '错误：输出目录必须位于 BeatPeck.app 外。' >&2; exit 1 ;;
esac
staging=$(mktemp -d "$output/.beatpeck-dmg.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
trap 'exit 1' HUP INT TERM

mkdir "$staging/image"
if [ -n "${BEATPECK_DMG_LAYOUT:-}" ]; then
  cp "$BEATPECK_DMG_LAYOUT" "$staging/image/.DS_Store"
fi
ditto "$app" "$staging/image/BeatPeck.app"
ln -s /Applications "$staging/image/Applications"
swiftc -DSIGNER "$repo_root/macos/updater/main.swift" -o "$staging/sign"
codesign --verify --deep --strict "$staging/image/BeatPeck.app"
"$staging/sign" "$staging/image/BeatPeck.app" "$staging/image/.beatpeck.sig"
hdiutil create -volname BeatPeck -srcfolder "$staging/image" -format UDZO "$staging/BeatPeck-macOS-Universal.dmg"
mv -f "$staging/BeatPeck-macOS-Universal.dmg" "$output/BeatPeck-macOS-Universal.dmg"
printf 'macOS Universal DMG：%s/BeatPeck-macOS-Universal.dmg\n' "$output"
