#!/bin/sh
# Build the adapter from pinned source and place the signed framework in the build output or app bundle.
# Usage: scripts/build-media-adapter.sh [output.framework] [signing identity]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUTPUT=${1:-$ROOT/build/MediaRemoteAdapter.framework}
ID=${2:--}
REVISION=9e9dcbe4f05e322a35e818c256b3e960c3a74f28
SHA=cc5825008976847b899f012bab27ebc80c2107fe34f5cace71fdc8468a847a2c
ARCHIVE="$ROOT/build/mediaremote-adapter-$REVISION.tar.gz"

mkdir -p "$ROOT/build"
TMP=$(mktemp -d "$ROOT/build/mediaremote-adapter.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
verified() { [ -f "$1" ] && [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$SHA" ]; }

if ! verified "$ARCHIVE"; then
    curl -fsSL --retry 2 -o "$TMP/source.tar.gz" "https://codeload.github.com/ungive/mediaremote-adapter/tar.gz/$REVISION"
    verified "$TMP/source.tar.gz" || { echo "error: MediaRemote adapter source checksum mismatch" >&2; exit 1; }
    mv "$TMP/source.tar.gz" "$ARCHIVE"
fi

SOURCE="$TMP/source"
FRAMEWORK="$TMP/MediaRemoteAdapter.framework"
mkdir "$SOURCE"
tar -xzf "$ARCHIVE" -C "$SOURCE" --strip-components 1
cp -R "$ROOT/mediaremote-adapter/MediaRemoteAdapter.framework" "$FRAMEWORK"
xcrun --sdk macosx clang -dynamiclib -fobjc-arc \
    -arch arm64 -arch x86_64 -mmacosx-version-min=26.0 \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -I"$SOURCE/include" -I"$SOURCE/src" \
    -install_name '@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter' \
    -o "$FRAMEWORK/Versions/A/MediaRemoteAdapter" \
    "$SOURCE"/src/adapter/*.m "$SOURCE"/src/private/*.m "$SOURCE"/src/utility/*.m \
    "$ROOT/mediaremote-adapter/liqviz-up-next.m"
codesign --force -s "$ID" "$FRAMEWORK"
codesign --verify --strict "$FRAMEWORK"
ditto "$FRAMEWORK" "$OUTPUT"
