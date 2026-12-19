#!/bin/sh
set -eu

# Xcode launched from Finder does not inherit the developer's shell profile.
export PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin"
if ! command -v cargo >/dev/null || ! command -v cmake >/dev/null; then
  echo "error: BeatPeck requires Rust (Cargo) and CMake to build the audio engine." >&2
  exit 1
fi

manifest="$PROJECT_DIR/../native/audio_core/Cargo.toml"
target_dir="$TARGET_TEMP_DIR/audio_core"
frameworks_dir="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"

profile=release
if [ "$CONFIGURATION" = Debug ]; then
  profile=debug
fi

build_slice() {
  target=$1
  set -- --locked --manifest-path "$manifest" --target-dir "$target_dir" --target "$target"
  if [ "$profile" = release ]; then
    set -- "$@" --release
  fi
  cargo build "$@"
}

# ARCHS is a space-separated list supplied by Xcode.
set -f
set --
for arch in $ARCHS; do
  case "$arch" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) echo "error: Unsupported macOS audio architecture: $arch" >&2; exit 1 ;;
  esac
  build_slice "$target"
  set -- "$@" "$target_dir/$target/$profile/libaudio_core.dylib"
done

if [ "$#" -eq 0 ]; then
  echo "error: Xcode did not supply any architectures for the audio engine." >&2
  exit 1
fi

library="$target_dir/libaudio_core.dylib"
if [ "$#" -eq 1 ]; then
  cp "$1" "$library"
else
  xcrun lipo -create "$@" -output "$library"
fi

# Match Flutter's embedding phase. Sign nested code before Xcode signs the app.
if [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${CODE_SIGNING_REQUIRED:-}" != NO ]; then
  codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$library"
fi
mkdir -p "$frameworks_dir"
cp "$library" "$frameworks_dir/libaudio_core.dylib"

if [ -n "${BEATPECK_FFMPEG_PATH:-}" ]; then
  # The supplied standalone encoder must support every requested app slice.
  for arch in $ARCHS; do
    xcrun lipo "$BEATPECK_FFMPEG_PATH" -verify_arch "$arch"
  done
  helpers="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
  mkdir -p "$helpers"
  install -m 755 "$BEATPECK_FFMPEG_PATH" "$helpers/ffmpeg"
  if [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${CODE_SIGNING_REQUIRED:-}" != NO ]; then
    codesign --force --options runtime --sign "$EXPANDED_CODE_SIGN_IDENTITY" \
      --entitlements "$PROJECT_DIR/Runner/AudioEncoder.entitlements" "$helpers/ffmpeg"
  fi
fi
