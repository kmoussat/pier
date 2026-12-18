# Releasing Pier

## Build
    Scripts/build-deps.sh          # once: universal libusb, ntfs-3g, fuse2fs (checksum-verified sources)
    VERSION=0.1.0 Scripts/build-pkg.sh   # dist/Pier-0.1.0.pkg, uninstall.sh, SHA256SUMS.txt

The app is universal (arm64 + x86_64) and ad-hoc signed; the package is not signed or notarized. Users right-click the package and choose Open.

## What the installer does
- Installs `/Applications/Pier.app` (not relocatable) and puts `uninstall.sh` inside the app (`Contents/Resources`).
- `postinstall` removes a stale launchd job for the helper (`launchctl bootout system/io.github.kmoussat.pier.helper`). Without this, an install at a new path (or an upgrade) leaves launchd pointing at the old bundle and the helper dies with exit 78. The app registers the helper again on demand (one approval in System Settings > General > Login Items & Extensions).
- It changes no system setting and installs no kernel extension. FUSE-T and Android platform-tools are separate (`brew install --cask fuse-t android-platform-tools`).

## Uninstall
`/Applications/Pier.app/Contents/Resources/uninstall.sh [--purge]`: stops Pier, unregisters the helper, unmounts `/Volumes/Pier-*`, removes the app and the package receipt.

## With a paid Apple Developer ID (not available yet)
Set `APP_SIGN_ID="Developer ID Application: ..."` and `PKG_SIGN_ID="Developer ID Installer: ..."`, add the hardened runtime (`--options runtime`) and entitlements for the helper and tools, then `xcrun notarytool submit ... --wait` and `xcrun stapler staple`. Tighten the helper's XPC requirement from the app identifier to identifier plus team ID. See `~/.claude/shared/MAC_APP_RELEASE_CONTEXT.md` for the standard recipe.

## Tested (2026-12-18, Apple Silicon, macOS 26)
Fresh install and upgrade via `installer -pkg` (both succeeded); helper registers and answers over XPC after each; helper refuses internal disks and policy-blocked disks. Not tested: a clean Mac that never had Pier, Intel hardware, notarization.
