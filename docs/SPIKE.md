# Pier feasibility spike

Started 2026-12-17. Machine: Apple Silicon Mac, macOS 26.7.3 (25G342), Swift 6.4, Command Line Tools only (no full Xcode: `xcodebuild` unavailable).

## Findings so far (verified on this machine, read-only)

### F1. FSKit is present and complete in the macOS 26 SDK
- `FSKit.framework` headers found in the CLT SDK (FSUnaryFileSystem, FSVolume, FSResource, FSClient, ...).
- Apple itself ships its filesystems as FSKit modules on this OS: `/System/Library/ExtensionKit/Extensions/com.apple.fskit.exfat.appex`, `...msdos.appex`, `...ftp.appex`. So the model is production-proven.
- `/System/Library/Filesystems/ntfs.fs` exists: the built-in NTFS driver (read-only by default; unchanged route for read).

### F2. Resource types decide what FSKit can host
- `FSBlockDeviceResource`: disk partitions (NTFS, ext4, XFS, Btrfs, F2FS). Right fit for block filesystems.
- `FSGenericURLResource` (API v2): an abstract URL whose meaning is entirely up to the module, with schemes declared in Info.plist key `FSSupportedSchemes`. Apple's `ftp` module is the model. **This makes an `mtp://` scheme a candidate for exposing Android phones as a true Finder volume through FSKit**, instead of File Provider. Needs a prototype to confirm.
- `FSPathURLResource` (v2): a file path (disk images) for loop-style mounts; useful for CI tests without real drives.
- `FSClient.mountSingleVolume(resource:bundleID:options:)` (API v3) mounts under /Volumes but requires the **`com.apple.developer.fskit.mount` entitlement**. Opening real `/dev/diskN` also needs an entitlement; the `mount(8)` proxy route lets root mount without it.
- Extensions must be enabled by the user in System Settings > File System Extensions; `FSClient` can open that pane.

### F3. Entitlements are the gating problem
Restricted FSKit entitlements are not available to ad-hoc or free-team signing (to verify with a build: see next steps). Expect that distributing an FSKit module needs a paid Apple Developer Program team, and possibly Apple approval. Only two "Apple Development" identities exist locally; no Developer ID. See `~/.claude/shared/MAC_APP_RELEASE_CONTEXT.md`.

### F4. Tooling on this Mac
- Present: Swift, git, gh (logged in as kmoussat), Homebrew, libusb, OpenMTP, Google Android File Transfer, Android Studio.
- Missing: libmtp, ntfs-3g, FUSE-T, macFUSE, adb (platform-tools).
- Homebrew: cask `fuse-t` 1.2.9 (pkg installer, kext-less), formula `libmtp` 1.1.23, formula `ntfs-3g` exists. Nothing installed yet.
- Hardware right now: no external drive and no Android phone attached, so real-device tests are blocked until Ken connects one.

## Verdict so far
- Block filesystems via FSKit: technically viable, gated by signing/entitlements.
- MTP via FSKit URL resource: promising, unproven.
- Fallback with no restricted entitlements: FUSE-T (+ ntfs-3g, libmtp) with an ad-hoc signed app; needs a user-installed FUSE-T pkg (sudo).

## Next steps (in order)
1. Ask Ken: is the Apple account paid? (decides FSKit now vs FUSE-T now)
2. Free-route test: install libmtp, build a tiny `mtp-list` Swift/C tool against libusb/libmtp; run it when a phone is plugged in (File Transfer mode).
3. Install FUSE-T + ntfs-3g (needs sudo for the pkg) and mount a test NTFS disk image read/write; time a copy.
4. Try building a minimal hand-assembled FSKit appex (hello-world volume on an `FSPathURLResource`) with the Apple Development identity and record exactly which entitlement/profile errors appear.
5. Record results here; update the plan.
