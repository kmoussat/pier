#!/bin/bash
# Builds dist/Pier-VERSION.pkg (universal, ad-hoc signed app, unsigned installer, not notarized). Usage: VERSION=0.1.0 Scripts/build-pkg.sh
# With a Developer ID: set APP_SIGN_ID / PKG_SIGN_ID (see Scripts/build-app.sh and docs/RELEASE.md).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${VERSION:-0.1.0}; BID=io.github.kmoussat.pier; OUT=dist
VERSION=$VERSION Scripts/build-app.sh >/dev/null
STAGE=$(mktemp -d); mkdir "$STAGE/root"
ditto --norsrc --noextattr --noqtn "$OUT/Pier.app" "$STAGE/root/Pier.app"
cp Installer/uninstall.sh "$STAGE/root/Pier.app/Contents/Resources/uninstall.sh"
codesign --force --sign "${APP_SIGN_ID:--}" "$STAGE/root/Pier.app"
export COPYFILE_DISABLE=1
pkgbuild --analyze --root "$STAGE/root" "$STAGE.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$STAGE.plist"
pkgbuild --root "$STAGE/root" --component-plist "$STAGE.plist" --identifier "$BID" --version "$VERSION" --scripts Installer/scripts --install-location /Applications "$OUT/Pier-component.pkg" >/dev/null
sed "s/@VERSION@/$VERSION/g; s/@BID@/$BID/g" Installer/distribution.xml > "$STAGE/distribution.xml"
mkdir "$STAGE/res"; cp Installer/license.txt "$STAGE/res/"; for f in welcome conclusion; do sed "s/@VERSION@/$VERSION/g" Installer/$f.html > "$STAGE/res/$f.html"; done
SIGN=(); [ -n "${PKG_SIGN_ID:-}" ] && SIGN=(--sign "$PKG_SIGN_ID")
productbuild --distribution "$STAGE/distribution.xml" --resources "$STAGE/res" --package-path "$OUT" ${SIGN[@]+"${SIGN[@]}"} "$OUT/Pier-$VERSION.pkg" >/dev/null
rm -rf "$OUT/Pier-component.pkg" "$STAGE" "$STAGE.plist"
cp Installer/uninstall.sh "$OUT/uninstall.sh"
(cd "$OUT" && shasum -a 256 "Pier-$VERSION.pkg" uninstall.sh > SHA256SUMS.txt)
echo "built $OUT/Pier-$VERSION.pkg"; cat "$OUT/SHA256SUMS.txt"
pkgutil --payload-files "$OUT/Pier-$VERSION.pkg" | head -3
