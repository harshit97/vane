#!/usr/bin/env bash
# Package Vane.app into a signed zip (via ditto), drag-to-Applications DMG, and SHA256SUMS.txt.
# Usage: ./scripts/package-release.sh <version>   (e.g. 1.0.0 or v1.0.0)
set -euo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$REPO_DIR"

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" != "arm64" ]]; then
  echo "error: package-release.sh requires Apple Silicon (arm64), found '$HOST_ARCH'" >&2
  exit 1
fi

RAW_VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)}"
VERSION="${RAW_VERSION#v}"

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "error: invalid version '$RAW_VERSION' (expected SemVer like 1.0.0)" >&2
  exit 1
fi

# Monotonic numeric CFBundleVersion derived from MAJOR.MINOR.PATCH
BASE_VERSION="${VERSION%%-*}"
IFS='.' read -r MAJOR MINOR PATCH <<< "$BASE_VERSION"
BUILD_NUM=$((10#$MAJOR * 10000 + 10#$MINOR * 100 + 10#$PATCH))

echo "==> Building Vane $VERSION (build $BUILD_NUM)..."
make release VERSION="$VERSION" BUILD_NUM="$BUILD_NUM"

DIST_DIR="$REPO_DIR/dist"
ZIP_NAME="Vane-${VERSION}-arm64.zip"
DMG_NAME="Vane-${VERSION}-arm64.dmg"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SUMS_PATH="$DIST_DIR/SHA256SUMS.txt"

rm -f "$ZIP_PATH" "$DMG_PATH" "$SUMS_PATH"

echo "==> Creating $ZIP_NAME (ditto preserves code signature)..."
/usr/bin/ditto -c -k --keepParent --sequesterRsrc "$DIST_DIR/Vane.app" "$ZIP_PATH"

echo "==> Creating $DMG_NAME..."
DMG_STAGE="$(mktemp -d)"
trap 'rm -rf "$DMG_STAGE"' EXIT
/usr/bin/ditto "$DIST_DIR/Vane.app" "$DMG_STAGE/Vane.app"
ln -s /Applications "$DMG_STAGE/Applications"
/usr/bin/hdiutil create \
  -volname "Vane $VERSION" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

echo "==> Computing SHA-256 checksums..."
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "$SUMS_PATH"
)

echo "==> Release artifacts ready:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$SUMS_PATH"
cat "$SUMS_PATH"
