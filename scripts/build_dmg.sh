#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_PATH="$PROJECT_ROOT/MacBreathe.xcodeproj"
SCHEME="MacBreathe"
CONFIGURATION="Release"
APP_NAME="MacBreathe.app"
VOLUME_NAME="MacBreathe"
OUTPUT_DIR="$PROJECT_ROOT/dist"
OUTPUT_DMG="${1:-$OUTPUT_DIR/MacBreathe.dmg}"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/macbreathe-dmg.XXXXXX")"
DERIVED_DATA="$TMP_ROOT/DerivedData"
STAGING_DIR="$TMP_ROOT/staging"

cleanup() {
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

mkdir -p "$(dirname "$OUTPUT_DMG")" "$STAGING_DIR"

echo "==> Building $SCHEME ($CONFIGURATION)..."
xcodebuild \
    -project "$PROJECT_PATH" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$DERIVED_DATA" \
    -destination "platform=macOS" \
    build

BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "Error: Expected built app not found at $BUILT_APP" >&2
    exit 1
fi

echo "==> Verifying app bundle signature..."
codesign --verify --deep --strict --verbose=2 "$BUILT_APP"

echo "==> Staging DMG contents..."
cp -R "$BUILT_APP" "$STAGING_DIR/$APP_NAME"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating DMG at $OUTPUT_DMG..."
rm -f "$OUTPUT_DMG"
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$OUTPUT_DMG"

echo "==> Verifying DMG integrity..."
hdiutil verify "$OUTPUT_DMG"

CHECKSUM_FILE="$OUTPUT_DMG.sha256"
echo "==> Writing SHA-256 checksum..."
(
    cd "$(dirname "$OUTPUT_DMG")"
    shasum -a 256 "$(basename "$OUTPUT_DMG")" > "$(basename "$CHECKSUM_FILE")"
)
cat "$CHECKSUM_FILE"

echo "==> Done: $OUTPUT_DMG"
ls -lh "$OUTPUT_DMG" "$CHECKSUM_FILE"
