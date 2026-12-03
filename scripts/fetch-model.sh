#!/bin/sh
# Downloads the stem separator's model (StemgenRT v0.7 "independent", ONNX, 32 MB) to build/, for building from
# source. Tries this project's own release first, then the original StemgenRT release, and accepts the file only
# if its SHA-256 matches. The .dmg already contains the model; app users never need this.
#
# The weights are CC BY-NC-SA 4.0 (Axel Delafosse / StemgenRT); see licenses/StemgenRT-WEIGHTS-LICENSE.md.
set -e
cd "$(dirname "$0")/.."
OUT=build/stemgenrt-independent.onnx
SHA=0a49388dd2a47986ab9a161c8764c22853b4d601c188ac052eb530f076d513c7
URLS="https://github.com/TrizteX/Liqviz/releases/download/model-v0.7.0/stemgenrt-independent.onnx
https://github.com/sweetspotsoundsystem/StemgenRT-5.8/releases/download/v0.7.0/independent.onnx"

ok() { [ -f "$1" ] && [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$SHA" ]; }

if ok "$OUT"; then echo "model already in place: $OUT"; exit 0; fi
mkdir -p build
for url in $URLS; do
    echo "downloading $url"
    if curl -fsSL --retry 2 -o "$OUT.part" "$url" && ok "$OUT.part"; then
        mv "$OUT.part" "$OUT"
        echo "model ready: $OUT"
        exit 0
    fi
    echo "  failed or checksum differs; trying the next source"
done
rm -f "$OUT.part"
echo "error: could not get a model with SHA-256 $SHA" >&2
exit 1
