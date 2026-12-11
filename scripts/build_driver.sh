#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER_NAME="ZH3Audio"
BUNDLE_DIR="$ROOT_DIR/${DRIVER_NAME}.driver"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"

echo "Building ${DRIVER_NAME}.driver (arm64 + x86_64)..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR"

clang -bundle -O2 -fPIC -fvisibility=hidden \
    -arch arm64 -arch x86_64 \
    -mmacosx-version-min=14.0 \
    -I"$ROOT_DIR/Sources/CZH3Shared/include" \
    -framework CoreFoundation \
    -framework CoreAudio \
    "$ROOT_DIR/Driver/ZH3AudioDriver.c" \
    -o "$MACOS_DIR/${DRIVER_NAME}"

cp "$ROOT_DIR/Driver/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"

SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/{print $2; exit}' || true)"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="-"
fi

echo "Signing ${DRIVER_NAME}.driver with identity: $SIGN_ID"
codesign --force --sign "$SIGN_ID" "$BUNDLE_DIR"
echo "Packaged driver: $BUNDLE_DIR"
