#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RAW_VERSION="${1:-0.3.0}"
if [[ "$RAW_VERSION" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
  SEMVER="${RAW_VERSION#v}"
  TAG="v${SEMVER}"
else
  SEMVER="0.3.0"
  TAG="v0.3.0"
fi

ARCH="$(uname -m)"
FREESKYDIVE_VERSION="$SEMVER" ./scripts/package-app.sh

APP="$ROOT/dist/FreeSkydive.app"
if [[ ! -d "$APP" ]]; then
  echo "ERROR: Expected bundle missing at $APP" >&2
  exit 1
fi

echo "[5/7] Running privacy & portability audit on FreeSkydive.app..."
if grep -rnI "/Users/" "$APP" >/dev/null 2>&1; then
  echo "ERROR: Found hardcoded /Users/ path inside text resources of $APP:" >&2
  grep -rnI "/Users/" "$APP" >&2
  exit 1
fi
if strings "$APP/Contents/MacOS/FreeSkydive" "$APP/Contents/Resources/engine/native-mac/bin/freeskydive-native" | grep -E "/Users/[^/]+" >/dev/null 2>&1; then
  echo "ERROR: Found hardcoded /Users/ path inside compiled Mach-O binaries" >&2
  exit 1
fi

OUT_DIR="$ROOT/dist/release"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

ZIP_NAME="FreeSkydive-${TAG}-macos-${ARCH}.zip"
DMG_NAME="FreeSkydive-${TAG}-macos-${ARCH}.dmg"

echo "[6/7] Creating notarization-friendly ZIP ($ZIP_NAME)..."
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT_DIR/$ZIP_NAME"

VERIFY_TMP="$(mktemp -d)"
trap 'rm -rf "$VERIFY_TMP"' EXIT
ditto -x -k "$OUT_DIR/$ZIP_NAME" "$VERIFY_TMP/unzipped"
codesign --verify --strict --verbose=2 "$VERIFY_TMP/unzipped/FreeSkydive.app"

echo "[7/7] Creating drag-to-Applications DMG ($DMG_NAME)..."
STAGE_DIR="$VERIFY_TMP/dmg-stage"
mkdir -p "$STAGE_DIR"
cp -R "$APP" "$STAGE_DIR/FreeSkydive.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "FreeSkydive ${TAG}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$OUT_DIR/$DMG_NAME" >/dev/null

hdiutil verify "$OUT_DIR/$DMG_NAME" >/dev/null

(
  cd "$OUT_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

echo "Release artifacts ready in $OUT_DIR:"
cat "$OUT_DIR/SHA256SUMS.txt"
