#!/bin/bash
# Builds dist/Pier.app (ad-hoc signed). Usage: Scripts/build-app.sh
# Needs: Swift toolchain, `brew install libusb` (deep check). arm64 only for now: a universal build needs an x86_64 libusb.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${VERSION:-0.1.0}
swift build -c release
BIN=$(swift build -c release --show-bin-path)
APP=dist/Pier.app; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/PierApp" "$APP/Contents/MacOS/Pier"; cp "$BIN/pier" "$APP/Contents/Helpers/pier"
cp -R "$BIN"/Pier_PierCore.bundle "$APP/Contents/Resources/" 2>/dev/null || true
# libusb is linked dynamically from Homebrew; bundle a copy so the app runs without it.
LIB=$(otool -L "$BIN/pier" | awk '/libusb-1.0/{print $1; exit}')
if [ -n "$LIB" ] && [ -f "$LIB" ]; then
  mkdir -p "$APP/Contents/Frameworks"; cp "$LIB" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
  for f in "$APP/Contents/MacOS/Pier" "$APP/Contents/Helpers/pier"; do install_name_tool -change "$LIB" "@executable_path/../Frameworks/libusb-1.0.0.dylib" "$f"; done
  install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
fi
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kmoussat.pier</string>
<key>CFBundleName</key><string>Pier</string><key>CFBundleDisplayName</key><string>Pier</string>
<key>CFBundleExecutable</key><string>Pier</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
</dict></plist>
PL
codesign --force --sign - "$APP/Contents/Frameworks/"*.dylib 2>/dev/null || true
codesign --force --sign - "$APP/Contents/Helpers/pier"
codesign --force --sign - "$APP"
codesign -dv "$APP" 2>&1 | grep -E "Identifier|Signature" || true
echo "built $APP"
