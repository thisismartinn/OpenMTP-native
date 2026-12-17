#!/usr/bin/env bash
# Assemble OpenMTPNative.app (+ optional DMG) from the SwiftPM release build.
#
#   ./Scripts/package-app.sh            # app + DMG
#   SKIP_DMG=1 ./Scripts/package-app.sh # app only
#   SIGN_IDENTITY="Developer ID Application: ..." ./Scripts/package-app.sh
#
# Without a paid Apple Developer ID the app is ad-hoc signed ("-"), which is
# enough for personal use on your own Mac (right-click → Open on first launch
# if Gatekeeper complains). Hardened-runtime/notarization require a paid ID.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="OpenMTP Native"
EXEC_NAME="OpenMTPNative"
BUNDLE_ID="com.thisismartinn.OpenMTPNative"
VERSION="${VERSION:-0.1.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP_DIR="$ROOT/build/$EXEC_NAME.app"
CONTENTS="$APP_DIR/Contents"

if [ -d "/Applications/Xcode.app" ]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

# --- Prerequisites: Kalam dylibs ---
if [ ! -f "$ROOT/Vendor/lib/arm64/kalam-seg5.dylib" ] || [ ! -f "$ROOT/Vendor/lib/arm64/libusb-seg5.dylib" ]; then
  echo "Kalam dylibs not found — building them first..."
  "$ROOT/Scripts/build-kalam.sh"
fi

# --- Release build ---
echo "building $EXEC_NAME (release)..."
swift build -c release --product "$EXEC_NAME"
BIN="$ROOT/.build/release/$EXEC_NAME"
[ -x "$BIN" ] || { echo "error: release binary not found at $BIN"; exit 1; }

# --- Assemble bundle ---
echo "assembling $APP_DIR ..."
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Frameworks" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/$EXEC_NAME"
chmod +x "$CONTENTS/MacOS/$EXEC_NAME"
cp "$ROOT/Vendor/lib/arm64/kalam-seg5.dylib" "$CONTENTS/Frameworks/"
cp "$ROOT/Vendor/lib/arm64/libusb-seg5.dylib" "$CONTENTS/Frameworks/"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$EXEC_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>
    <string>$EXEC_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

# --- App icon: bundled Assets/AppIcon.icns if present, else generated ---
if [ -f "$ROOT/Assets/AppIcon.icns" ]; then
  cp "$ROOT/Assets/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
  echo "app icon: Assets/AppIcon.icns"
else
  ICONSET="$ROOT/build/AppIcon.iconset"
  rm -rf "$ICONSET"
  if swift "$ROOT/Scripts/make-app-icon.swift" "$ICONSET" >/dev/null 2>&1 \
     && command -v iconutil >/dev/null \
     && iconutil -c icns -o "$CONTENTS/Resources/AppIcon.icns" "$ICONSET" >/dev/null 2>&1; then
    echo "app icon generated"
  else
    echo "warning: could not generate app icon (continuing without)"
  fi
  rm -rf "$ICONSET"
fi

# --- Sign (inside-out: dylibs, then binary/app) ---
echo "signing with identity: $SIGN_IDENTITY"
for dylib in "$CONTENTS/Frameworks"/*.dylib; do
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$dylib"
done
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$CONTENTS/MacOS/$EXEC_NAME"
if [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none --options runtime "$APP_DIR"
else
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"
echo "signature OK"

# --- DMG (optional, default on) ---
if [ "${SKIP_DMG:-0}" != "1" ]; then
  DMG_STAGING="$ROOT/build/dmg-root"
  rm -rf "$DMG_STAGING"
  mkdir -p "$DMG_STAGING"
  cp -R "$APP_DIR" "$DMG_STAGING/"
  ln -s /Applications "$DMG_STAGING/Applications"
  DMG="$ROOT/build/$EXEC_NAME-$VERSION.dmg"
  rm -f "$DMG"
  echo "creating $DMG ..."
  for attempt in 1 2 3; do
    if hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG" >/dev/null; then
      break
    fi
    if [ "$attempt" -eq 3 ]; then
      echo "error: hdiutil create failed after 3 attempts" >&2
      exit 1
    fi
    echo "hdiutil create failed (attempt $attempt), retrying..." >&2
    rm -f "$DMG"
    sleep 2
  done
  rm -rf "$DMG_STAGING"
  ls -lh "$DMG"
fi

echo ""
echo "done:"
echo "  app: $APP_DIR"
[ -f "$ROOT/build/$EXEC_NAME-$VERSION.dmg" ] && echo "  dmg: $ROOT/build/$EXEC_NAME-$VERSION.dmg"
echo ""
echo "run:  open \"$APP_DIR\"        (ad-hoc signed: right-click → Open on first launch if needed)"
echo "      OPENMTP_DEBUG=1 \"$APP_DIR/Contents/MacOS/$EXEC_NAME\"        (real device by default; OPENMTP_USE_MOCK_DEVICE=1 for the mock)"
