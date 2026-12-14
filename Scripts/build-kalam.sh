#!/usr/bin/env bash
# Build the Kalam MTP kernel (vendored in Vendor/kalam-src) as a c-shared
# library for Swift to link/dlopen.
#
# This is a shell re-implementation of upstream's
# ffi/kalam/native/scripts/build-arm-seg5.mjs (zx/Node), which is required
# on macOS 26+ : Go >= 1.26 emits correct chained-fixups seg_count metadata,
# without which macOS 27 refuses to dlopen the dylib
# ("chained fixups, seg_count does not match number of segments").
#
# Output: Vendor/lib/arm64/kalam-seg5.dylib (+ generated .h)
#         Vendor/lib/arm64/libusb-seg5.dylib  (referenced via @loader_path)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/kalam-src"
OUT_DIR="$ROOT/Vendor/lib/arm64"
ARCH="arm64" # GOARCH; this build host is arm64. Universal builds are TODO.

LIBUSB_VERSION="1.0.30"
LIBUSB_BOTTLE_SHA="184daaa6108f0a56eb72c58cc4124dbbb0b54a655632dffdf8334569d71e2a34"
LIBUSB_ID="libusb_${LIBUSB_VERSION}_tahoe_darwin_${ARCH}"
CACHE_DIR="$ROOT/.kalam-build/libusb_cache"
EXTRACTED="$CACHE_DIR/$LIBUSB_ID"
TARBALL="$CACHE_DIR/${LIBUSB_ID}.tar.gz"

command -v go >/dev/null || { echo "error: go not found (brew install go)"; exit 1; }

# --- Go >= 1.26 check (seg5 fix, see header above) ---
GO_VER="$(go version | sed -E 's/.*go([0-9]+)\.([0-9]+).*/\1 \2/')"
read -r GO_MAJOR GO_MINOR <<< "$GO_VER"
if [ "$GO_MAJOR" -lt 1 ] || { [ "$GO_MAJOR" -eq 1 ] && [ "$GO_MINOR" -lt 26 ]; }; then
  echo "error: Go >= 1.26 required to build a macOS 26/27-loadable kalam.dylib (found: $(go version))"
  exit 1
fi
echo "using $(go version) (>= 1.26 required) -- ok"

export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"

# --- libusb bottle (pinned Homebrew bottle, same as upstream seg5 script) ---
mkdir -p "$CACHE_DIR" "$OUT_DIR"
if [ ! -f "$TARBALL" ]; then
  echo "downloading libusb $LIBUSB_VERSION bottle..."
  curl -L -H "Authorization: Bearer QQ==" -o "$TARBALL" \
    "https://ghcr.io/v2/homebrew/core/libusb/blobs/sha256:${LIBUSB_BOTTLE_SHA}"
fi
if [ ! -d "$EXTRACTED" ]; then
  echo "extracting libusb bottle..."
  mkdir -p "$EXTRACTED"
  tar -xf "$TARBALL" -C "$EXTRACTED" --no-same-permissions
  chmod -R +w "$EXTRACTED"
fi

PKGCONFIG_DIR="$EXTRACTED/libusb/$LIBUSB_VERSION/lib/pkgconfig"
# Point the bottle's .pc file at the extracted tree instead of a Cellar path.
sed -i '' "s|@@HOMEBREW_CELLAR@@|$EXTRACTED|g" "$PKGCONFIG_DIR/libusb-1.0.pc"

LIBUSB_SRC="$EXTRACTED/libusb/$LIBUSB_VERSION/lib/libusb-1.0.0.dylib"
# kalam-seg5.dylib must reference libusb as @loader_path/libusb-seg5.dylib,
# so fix the install name both in the copy we ship and in the one we link against.
install_name_tool -id "@loader_path/libusb-seg5.dylib" "$LIBUSB_SRC"
# install_name_tool invalidates the bottle's code signature; on Apple Silicon
# an invalidly-signed page is SIGKILLed at load time. Re-sign ad-hoc.
codesign --force --sign - "$LIBUSB_SRC"
cp "$LIBUSB_SRC" "$OUT_DIR/libusb-seg5.dylib"
codesign --force --sign - "$OUT_DIR/libusb-seg5.dylib"

# --- Build kalam (c-shared) ---
echo "building kalam-seg5.dylib ($ARCH)..."
(
  cd "$SRC"
  CGO_ENABLED=1 \
  PKG_CONFIG_PATH="$PKGCONFIG_DIR" \
  CGO_CFLAGS="-Wno-deprecated-declarations" \
  GOARCH="$ARCH" GOOS="darwin" \
  go build -v -trimpath \
    -o "$OUT_DIR/kalam-seg5.dylib" -buildmode=c-shared ./*.go
)
codesign --force --sign - "$OUT_DIR/kalam-seg5.dylib"

echo ""
echo "done:"
ls -lh "$OUT_DIR"
echo ""
echo "exported symbols (checking Kalam FFI):"
nm -g "$OUT_DIR/kalam-seg5.dylib" | grep -E " _(Initialize|FetchDeviceInfo|FetchStorages|Walk|MakeDirectory|RenameFile|DeleteFile|FileExists|UploadFiles|DownloadFiles|Dispose)$" || true
echo ""
echo "dependencies:"
otool -L "$OUT_DIR/kalam-seg5.dylib"
