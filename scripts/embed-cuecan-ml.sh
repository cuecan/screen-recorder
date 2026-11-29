#!/bin/sh
# Run by the CueCan target's "Embed cuecan-ml" build phase.
#
# cuecan-ml runs Smooth cut's model on MLX (docs/decisions.md, 102). It's built apart from the app by
# scripts/build-cuecan-ml.sh, because MLX's shaders need Xcode's Metal Toolchain and nothing else here
# should, into build/cuecan-ml/. This copies it and its Metal library into CueCan.app/Contents/Helpers,
# beside cuecan, and its Metal library into Contents/Resources, where cuecan-ml looks for it: code signing
# refuses a file that isn't code in Contents/Helpers. It signs the helper with the app's identity and the
# hardened runtime, the same way embed-cuecan-cli.sh signs cuecan.
#
# A Debug build without it still builds: Settings › Models says the helper is missing, and smoothed cuts
# play plain. A Release build fails without it.
set -eu

src="$SRCROOT/build/cuecan-ml"
dst="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"

if [ ! -x "$src/cuecan-ml" ] || [ ! -f "$src/mlx.metallib" ]; then
    if [ "$CONFIGURATION" = "Release" ]; then
        echo "error: cuecan-ml isn't built. Run scripts/build-cuecan-ml.sh first." >&2
        exit 1
    fi
    echo "note: cuecan-ml isn't built, so this copy can't smooth cuts. scripts/build-cuecan-ml.sh builds it."
    exit 0
fi

mkdir -p "$dst" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
cp -fp "$src/mlx.metallib" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/mlx.metallib"

if [ "${CODE_SIGNING_ALLOWED:-YES}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    timestamp="--timestamp=none"
    if [ "$CONFIGURATION" = "Release" ]; then
        timestamp="--timestamp"
    fi
    # Signed in a temporary folder and copied in, for the same reason as embed-cuecan-cli.sh.
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    ditto "$src/cuecan-ml" "$work/cuecan-ml"
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --options runtime "$timestamp" \
        --identifier "$PRODUCT_BUNDLE_IDENTIFIER.cuecan-ml" "$work/cuecan-ml"
    cp -fp "$work/cuecan-ml" "$dst/cuecan-ml"
else
    cp -fp "$src/cuecan-ml" "$dst/cuecan-ml"
fi
