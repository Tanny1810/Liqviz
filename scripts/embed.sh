#!/bin/sh
# Puts everything Liqviz.app needs besides its own code into the bundle: the audio helper, the stem separator
# (built here with cargo), the separator's model, the media adapter, and the icons. Then signs the nested code.
# Used by scripts/build-app.sh and by the Xcode project's "Embed helpers" build phase.
#
# Usage: scripts/embed.sh <Liqviz.app> <built liqviz-audio> <signing identity, "-" for ad-hoc>
# The model comes from $LIQVIZ_MODEL, default build/stemgenrt-independent.onnx (scripts/fetch-model.sh gets it).
set -e
APP=$1 AUDIO=$2 ID=${3:--}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MODEL=${LIQVIZ_MODEL:-$ROOT/build/stemgenrt-independent.onnx}
C=$APP/Contents
# Xcode runs build phases with a minimal PATH; cargo usually lives in one of these.
PATH=$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:/usr/local/bin:$PATH

[ -f "$MODEL" ] || { echo "error: model not found: $MODEL (run scripts/fetch-model.sh)"; exit 1; }
command -v cargo >/dev/null || { echo "error: cargo not found; install Rust from https://rustup.rs"; exit 1; }

mkdir -p "$C/MacOS" "$C/Resources" "$C/Frameworks"
# Error messages carry source paths; write the home folder as ~ so the binary does not carry the builder's username.
RUSTFLAGS="--remap-path-prefix=$HOME=~" cargo build --release --quiet --manifest-path "$ROOT/Liqviz/Separator/Cargo.toml"
cp "$ROOT/Liqviz/Separator/target/release/liqviz-stems" "$C/MacOS/liqviz-stems"
cp "$AUDIO" "$C/MacOS/liqviz-audio"
cp "$MODEL" "$C/Resources/stemgenrt-independent.onnx"
cp "$ROOT/mediaremote-adapter/mediaremote-adapter.pl" "$C/Resources/"
# Credits and licences travel with the app. (In the development repo they wait in publish/ until release.)
DOCS=$ROOT; [ -d "$ROOT/publish" ] && DOCS=$ROOT/publish
cp "$DOCS/THIRD_PARTY_NOTICES.md" "$C/Resources/"
rm -rf "$C/Resources/licenses"; cp -R "$DOCS/licenses" "$C/Resources/licenses"
cp "$ROOT/Liqviz/Icon/AppIcon.icns" "$ROOT/Liqviz/Icon/MenuBarIcon.png" "$ROOT/Liqviz/Icon/MenuBarIcon@2x.png" "$C/Resources/"
rm -rf "$C/Frameworks/MediaRemoteAdapter.framework"
cp -R "$ROOT/mediaremote-adapter/MediaRemoteAdapter.framework" "$C/Frameworks/"

codesign --force -s "$ID" "$C/Frameworks/MediaRemoteAdapter.framework"
codesign --force -s "$ID" "$C/MacOS/liqviz-audio" "$C/MacOS/liqviz-stems"
