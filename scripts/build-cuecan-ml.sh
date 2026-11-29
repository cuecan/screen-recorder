#!/bin/zsh
# Builds the `cuecan-ml` helper (Packages/CueCanML) for Apple silicon, with the Metal shaders MLX needs.
#
#   scripts/build-cuecan-ml.sh [<out-dir>]
#
# Writes <out-dir>/cuecan-ml and <out-dir>/mlx.metallib side by side (default: build/cuecan-ml/ in the
# repository). MLX loads `mlx.metallib` from the folder its executable is in, so the two go together into
# CueCan.app/Contents/Helpers/. Nothing is signed here.
#
# SwiftPM's own build can't compile MLX's .metal files on this setup, so this uses xcodebuild, which needs
# Xcode's Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).
set -euo pipefail

REPO=${0:A:h:h}
OUT=${1:-$REPO/build/cuecan-ml}
OUT=${OUT:A}
DERIVED=$REPO/build/cuecan-ml-derived

mkdir -p "$OUT"
cd "$REPO/Packages/CueCanML"
# The package has one scheme, named after it; it builds the library, the executable and MLX.
xcodebuild build -scheme CueCanML -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" -quiet

PRODUCTS=$DERIVED/Build/Products/Release
METALLIB=$PRODUCTS/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib
[[ -x $PRODUCTS/cuecan-ml ]] || { echo "build-cuecan-ml: xcodebuild made no cuecan-ml" >&2; exit 1; }
[[ -f $METALLIB ]] || { echo "build-cuecan-ml: xcodebuild made no MLX metallib" >&2; exit 1; }

cp "$PRODUCTS/cuecan-ml" "$OUT/cuecan-ml"
cp "$METALLIB" "$OUT/mlx.metallib"
chmod 755 "$OUT/cuecan-ml"
chmod 644 "$OUT/mlx.metallib"
echo "$OUT/cuecan-ml"
echo "$OUT/mlx.metallib"
