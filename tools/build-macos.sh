#!/bin/sh
set -eu

usage() {
  cat <<'EOF'
用法: sh tools/build-macos.sh [universal|arm64|x86_64] [后端地址]

默认编译 Universal Release。后端地址也可通过 RHYTHM_API_BASE_URL 设置。
省略地址时，应用使用默认的本地后端 http://127.0.0.1:8080。
EOF
}

if [ "${1:-}" = --help ] || [ "${1:-}" = -h ]; then
  usage
  exit 0
fi

if [ "$#" -gt 2 ]; then
  usage >&2
  exit 2
fi

case "${1:-universal}" in
  universal) architectures='arm64 x86_64'; rust_targets='aarch64-apple-darwin x86_64-apple-darwin' ;;
  arm64) architectures=arm64; rust_targets=aarch64-apple-darwin ;;
  x86_64) architectures=x86_64; rust_targets=x86_64-apple-darwin ;;
  *) usage >&2; exit 2 ;;
esac
api_base_url=${2:-${RHYTHM_API_BASE_URL:-}}

if [ "$(uname -s)" != Darwin ]; then
  echo '错误：请在安装了 Xcode 的 Mac 上运行此脚本。' >&2
  exit 1
fi

export PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin"
for tool in flutter rustup cargo cmake; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf '错误：请安装 %s 并将其加入 PATH。\n' "$tool" >&2
    exit 1
  fi
done
xcodebuild -version >/dev/null

cd "$(dirname "$0")/.."
# The target list above contains only fixed Rust target names.
rustup target add $rust_targets

mkdir -p build/symbols
symbols=$(mktemp -d "$PWD/build/symbols/macos-${1:-universal}.XXXXXXXX")
set -- flutter build macos --release --obfuscate "--split-debug-info=$symbols" \
  --dart-define=BEATPECK_CLOUD_SCORE_RENDER=true
if [ -n "$api_base_url" ]; then
  set -- "$@" "--dart-define=RHYTHM_API_BASE_URL=$api_base_url"
fi
export FLUTTER_XCODE_ARCHS="$architectures"
if [ "${BEATPECK_DIRECT:-0}" = 1 ]; then
  : "${BEATPECK_FFMPEG_PATH:?Set the universal FFmpeg path}"
  "$@" --config-only
  xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
    -derivedDataPath "$PWD/build/macos" -destination 'generic/platform=macOS' \
    ARCHS="$architectures" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  sh tools/sign-macos-direct.sh
else
  "$@"
fi

app='build/macos/Build/Products/Release/BeatPeck.app'
for binary in "$app/Contents/MacOS/BeatPeck" "$app/Contents/Frameworks/libaudio_core.dylib"; do
  actual=$(xcrun lipo -archs "$binary")
  if [ "$actual" != "$architectures" ] &&
    { [ "$architectures" != 'arm64 x86_64' ] || [ "$actual" != 'x86_64 arm64' ]; }; then
    printf '错误：%s 的架构为 %s，预期为 %s。\n' "$binary" "$actual" "$architectures" >&2
    exit 1
  fi
done
printf '编译完成：%s/%s\n' "$PWD" "$app"
printf '私有 Dart 符号：%s\n' "$symbols"
