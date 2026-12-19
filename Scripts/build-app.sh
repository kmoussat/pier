#!/bin/bash
# Builds dist/Pier.app (ad-hoc signed). Usage: Scripts/build-app.sh
# Needs: Swift toolchain, `brew install libusb` (deep check). arm64 only for now: a universal build needs an x86_64 libusb.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${VERSION:-0.1.0}
ARCHS="--arch arm64 --arch x86_64"; [ "${ARM_ONLY:-0}" = 1 ] && ARCHS=""
swift build -c release $ARCHS
BIN=$(swift build -c release $ARCHS --show-bin-path)
FINAL=dist/Pier.app; APP=dist/.staging/Pier.app; rm -rf dist/.staging; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/PierApp" "$APP/Contents/MacOS/Pier"; cp "$BIN/pier" "$APP/Contents/Helpers/pier"; cp "$BIN/pier-helper" "$APP/Contents/Helpers/pier-helper"
mkdir -p "$APP/Contents/Library/LaunchDaemons"
cat > "$APP/Contents/Library/LaunchDaemons/io.github.kmoussat.pier.helper.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>io.github.kmoussat.pier.helper</string>
<key>BundleProgram</key><string>Contents/Helpers/pier-helper</string>
<key>MachServices</key><dict><key>io.github.kmoussat.pier.helper</key><true/></dict>
<key>AssociatedBundleIdentifiers</key><array><string>io.github.kmoussat.pier</string></array>
</dict></plist>
PL
cp -R "$BIN"/Pier_PierCore.bundle "$APP/Contents/Resources/" 2>/dev/null || true
mkdir -p "$APP/Contents/Resources/Scripts"; cp Scripts/quarantine-scan.sh "$APP/Contents/Resources/Scripts/"; cp -R Quarantine "$APP/Contents/Resources/Quarantine"
if [ -f ThirdParty/vm/Image ] && [ -f ThirdParty/vm/initramfs ]; then   # embedded mini-VM guest (kernel + initramfs; the signature disk lives in Application Support)
  swift build -c release --product pier-vm >/dev/null 2>&1 || true
  cp .build/release/pier-vm "$APP/Contents/Helpers/pier-vm" && codesign --force --sign "${SIGN_ID:--}" --entitlements Installer/vm.entitlements "$APP/Contents/Helpers/pier-vm"
  mkdir -p "$APP/Contents/Resources/VM"; cp ThirdParty/vm/Image ThirdParty/vm/initramfs "$APP/Contents/Resources/VM/"
fi
cp Resources/Pier.icns "$APP/Contents/Resources/Pier.icns"
cp -R Resources/App/*.lproj "$APP/Contents/Resources/"
# libusb is linked dynamically from Homebrew; bundle a copy so the app runs without it.
LIB=$(otool -L "$BIN/pier" | awk '/libusb-1.0/{print $1; exit}')
if [ -n "$LIB" ] && [ -f "$LIB" ]; then
  mkdir -p "$APP/Contents/Frameworks"; cp "$LIB" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
  for f in "$APP/Contents/MacOS/Pier" "$APP/Contents/Helpers/pier" "$APP/Contents/Helpers/pier-helper"; do install_name_tool -change "$LIB" "@executable_path/../Frameworks/libusb-1.0.0.dylib" "$f"; done
  install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$APP/Contents/Frameworks/libusb-1.0.0.dylib"
fi
# Filesystem tools (GPL, built from source: see docs/THIRD_PARTY.md). Staged from $PIER_TOOLS_SRC if present.
TP=ThirdParty/out
if [ -d "$TP/bin" ]; then
  for t in ntfs-3g ntfsfix mkntfs fuse2fs e2fsck mke2fs; do cp "$TP/bin/$t" "$APP/Contents/Helpers/$t" && echo "staged $t (universal)"; done
  mkdir -p "$APP/Contents/Frameworks"; cp "$TP/lib/libntfs-3g.92.dylib" "$APP/Contents/Frameworks/"
  install_name_tool -id "@rpath/libntfs-3g.92.dylib" "$APP/Contents/Frameworks/libntfs-3g.92.dylib"
  for t in ntfs-3g ntfsfix mkntfs; do for old in $(otool -L "$APP/Contents/Helpers/$t" | awk '/libntfs-3g/{print $1}' | sort -u); do install_name_tool -change "$old" "@executable_path/../Frameworks/libntfs-3g.92.dylib" "$APP/Contents/Helpers/$t" || true; done; done
else echo "note: ThirdParty/out missing (run Scripts/build-deps.sh); filesystem tools not bundled"; fi
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kmoussat.pier</string>
<key>CFBundleName</key><string>Pier</string><key>CFBundleDisplayName</key><string>Pier</string>
<key>CFBundleExecutable</key><string>Pier</string><key>CFBundleIconFile</key><string>Pier</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Pier lists nearby and paired Bluetooth devices and explains why one will not connect. It never pairs or sends anything without you asking.</string>
<key>NSLocalNetworkUsageDescription</key><string>Pier looks for phones and other devices on your Wi-Fi so you can connect to them. It only talks to devices on your own network.</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>fr</string><string>es</string><string>de</string></array>
</dict></plist>
PL
codesign --force --sign "${SIGN_ID:--}" "$APP/Contents/Frameworks/"*.dylib 2>/dev/null || true
for h in "$APP/Contents/Helpers/"*; do
  case "$(basename "$h")" in pier-helper) codesign --force --sign "${SIGN_ID:--}" --identifier io.github.kmoussat.pier.helper "$h";; pier-vm) codesign --force --sign "${SIGN_ID:--}" --entitlements Installer/vm.entitlements "$h";; *) codesign --force --sign "${SIGN_ID:--}" "$h";; esac
done
codesign --force --sign "${SIGN_ID:--}" "$APP"
codesign -dv "$APP" 2>&1 | grep -E "Identifier|Signature" || true
mkdir -p "$FINAL"; rsync -a --delete "$APP/" "$FINAL/"; rm -rf dist/.staging
echo "built $FINAL"
