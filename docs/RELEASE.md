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

## Signing and notarization: out of scope (decided by Ken, 2026-12-19)
No Developer ID and no notarization for now. The paid-account steps below are kept only as reference.

### Reference only: with a paid Apple Developer ID
Set `APP_SIGN_ID="Developer ID Application: ..."` and `PKG_SIGN_ID="Developer ID Installer: ..."`, add the hardened runtime (`--options runtime`) and entitlements for the helper and tools, then `xcrun notarytool submit ... --wait` and `xcrun stapler staple`. Tighten the helper's XPC requirement from the app identifier to identifier plus team ID. See `~/.claude/shared/MAC_APP_RELEASE_CONTEXT.md` for the standard recipe.

## Tested (2026-12-18, Apple Silicon, macOS 26)
Fresh install and upgrade via `installer -pkg` (both succeeded); helper registers and answers over XPC after each; helper refuses internal disks and policy-blocked disks. Not tested: a clean Mac that never had Pier, Intel hardware, notarization.

## Helper survives upgrades only with a stable signing identity (tested 2026-12-19)
- Ad-hoc signed helper: every rebuild or upgrade is killed by launchd (`OS_REASON_CODESIGNING`) until the user switches pier-helper off and on again in Login Items & Extensions.
- Signed with an Apple Development certificate (free account, team id stable): after the first approval, upgrades 0.3.2 to 0.3.3 to 0.3.4 (each with a changed helper binary) needed no new approval. The installer's postinstall removes the launchd job; registering again (`Pier --register-helper`, or the app does it by itself at launch when the helper does not answer) recreates it and the new helper runs.
- Build with `SIGN_ID=<certificate sha-1 hash> Scripts/build-app.sh` (use the hash: two certificates may share a name). Without SIGN_ID the build is ad-hoc and users must re-approve after each upgrade.
- Switching from ad-hoc to a certificate (or back) counts as a new identity: one re-approval.


## Release channels (decided 2026-12-19)
- There is one build. Developer Mode is a switch in Settings > Developer (off by default, with a confirmation step); there are no separate official and developer packages.
- Developer Mode only adds test-image features and the mini-VM explorer and copy-out for disk images. It never changes how real devices are gated.
