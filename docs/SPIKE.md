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

## Result: FSKit extension build test (2026-12-17, Apple account confirmed FREE)
Spike code: `spike/fskit-hello/` (hand-assembled host app + FSKit appex, built with `swiftc` and Command Line Tools only, universal arm64+x86_64; `build.sh adhoc|dev`; `list.swift` lists installed FSKit modules).
- Compiles and links fine against the CLT SDK (FSKit + ExtensionFoundation), no full Xcode needed. Entitlements copied from Apple's own exfat module: `com.apple.developer.fskit.fsmodule` + app sandbox.
- **Ad-hoc signed** copy in ~/Applications: not discovered. `FSClient.fetchInstalledExtensions` still lists only Apple's exfat, msdos, ftp.
- **Signed with the free Apple Development identity** (team LNV49K5X5F): signature is valid, but launching the extension is killed (exit 137). amfid log: `Restricted entitlements not validated, bailing out ... Code=-413 "No matching profile found"`. `spctl` also rejects the app. Still not discovered by FSKit.
- Conclusion: `com.apple.developer.fskit.fsmodule` is a restricted entitlement and needs a provisioning profile that only a paid Developer Program team (and possibly Apple approval) can obtain. **A free account cannot ship or even load an FSKit module on a normal Mac.** (Only a Mac with SIP/AMFI relaxed would load it, for local debugging only; not a product route, not attempted.)
- Test app removed from ~/Applications and unregistered from LaunchServices; no system state left behind.

## Updated verdict
- FSKit route: blocked until Ken joins the Apple Developer Program (about 99 USD per year, verify) and the entitlement is granted. Keep the `VolumeBackend` abstraction so it can be added later.
- Free route for the product now: FUSE-T (kext-less) + ntfs-3g / libmtp, with an ad-hoc signed app and `.pkg`. Next spike steps: libmtp tool (needs a phone), FUSE-T + ntfs-3g on a test disk image (needs admin password for the FUSE-T pkg).
- Open question to test: whether FUSE-T mounts work under macOS 26 for a non-root, ad-hoc signed app, and their performance.

## ntfs-3g spike, part 1 (2026-12-17, before FUSE-T)
- Homebrew's `ntfs-3g` formula is Linux-only. Plan: build from source (`tuxera/ntfs-3g` tag 2026.11.30, sha256 3a86ffaa...467d3 verified, from the Homebrew formula) against FUSE-T's libfuse. Autotools installed with brew (autoconf, automake, libtool; no sudo). Sources and build live under `spike/ntfs3g-src/` (git-ignored).
- Built the userland tools without FUSE (`--disable-ntfs-3g --with-fuse=none`): mkntfs, ntfsfix, ntfsls, ntfscp, ntfscat, ntfsinfo, ... all compile and run natively on Apple Silicon. (`make install` fails in an install hook, harmless; binaries are used from the build tree.)
- Made a 64 MB NTFS test image (`mkntfs -F -Q -L PIERTEST`), wrote a file with `ntfscp`, read it back with `ntfscat`, `ntfsfix -n` reports a clean volume (volume version 3.1).
- **Baseline: macOS 26 native NTFS** (attached the image with `hdiutil attach -nomount`, `diskutil mount`): mounts as `ntfs ... read-only ... fskit`, file readable, `touch` fails with "Read-only file system". So Apple's built-in NTFS is itself an FSKit module, read-only. Image detached afterwards.
- Pending: FUSE-T install (needs Ken's admin password in his own terminal: `brew install --cask fuse-t`), then build `ntfs-3g` with FUSE-T, mount the image read/write, copy files both ways, check checksums and speed.

## Result: ntfs-3g + FUSE-T read/write test (2026-12-17) - PASSED
Setup: FUSE-T 1.2.9 installed by Ken (`brew install --cask fuse-t`; packages `org.fuse-t.core` and `org.fuse-t.fskit`; libs in /usr/local/lib, headers /usr/local/include/fuse, app /Applications/fuse-t.app). ntfs-3g 2026.11.30 built from source against `libfuse-t` (configure with `--with-fuse=external --disable-mount-helper --disable-mtab`, `FUSE_MODULE_CFLAGS/LIBS` pointing to FUSE-T). Binary: `src2/src/.libs/ntfs-3g` (arm64, links @rpath/libfuse-t.dylib).
- Mounted the 64 MB NTFS image as a **normal user, no sudo, no kernel extension**: `ntfs-3g IMAGE MOUNTPOINT -o rw,volname=PIERTEST,no_detach`. Shows as `fuse-t:/PIERTEST ... (nfs ...)`, "Read-Write, NTFS 3.1".
- Tests, all OK: copy 30 MB random file in and out (SHA-256 identical), mkdir, create, rename, delete, rmdir, Unicode/Arabic/Chinese filename, 200-character filename, symlink; `umount` clean; afterwards `ntfsfix -n` reports a healthy volume and `ntfscat` of the file matches the original checksum.
- Speed (20 MB, local image, heavily cached, NOT a real-drive benchmark): write 0.08 s, read 0.04 s. Need a real USB disk to measure properly.
- Finding: macOS-side copies created AppleDouble `._*` files on the NTFS volume (`._link`, `._rand.bin`, ...). Pier must offer a setting to suppress/clean them (planned) and avoid creating them.
- Finding: `-f` is not an ntfs-3g option; foreground is `-o no_detach`.
- Not yet tested: a real block device (`/dev/diskN` needs root or the privileged helper), dirty/hibernated volume handling, sleep/wake and unplug during copy, Intel build, large (>2 TB) volumes, FUSE-T approval prompts on a fresh Mac, Finder sidebar appearance, Spotlight.
- Licensing note: ntfs-3g is GPL-2.0-or-later; FUSE-T is its own licence (check redistribution terms before bundling; for now Pier would depend on a user-installed FUSE-T). Pier is GPL-3.0-or-later (compatible with GPL-2.0-or-later).

## Updated verdict
Free route is viable: ad-hoc signed Pier + FUSE-T + ntfs-3g gives real NTFS read/write today on macOS 26 Apple Silicon with no restricted entitlements. Next: real USB NTFS disk test, ext4 (fuse2fs/lwext4) test, MTP (libmtp) test with a phone.

## Result: other filesystems and the USB key (2026-12-17)
### Real USB key: BLOCKED (hardware)
SanDisk "Cruzer Switch" (USB 2.0, behind a hub) is visible on the USB bus (mass-storage interface and SCSI logical unit enumerated) but macOS never created a disk node: no IOMedia, nothing in `diskutil list`, no mount. Likely a dead/unreadable stick, no medium, or a port/hub problem. Needs: replug on a direct port, try another stick. The real-device test (NTFS on real hardware, root access, speed, unplug) is still TODO.

### Native macOS filesystems (disk images via hdiutil, 48 MB each): all mount and accept writes
exFAT (fskit), FAT32/msdos (fskit), HFS+ (hfs), APFS, UDF (udf). NTFS is read-only (fskit). So Pier does not need drivers for these, only UX, repair and format tooling.

### ext2/3/4 read/write via fuse2fs on FUSE-T: PASSED (needs a small patch)
- e2fsprogs 1.47.4 (sha256 verified) `fuse2fs` builds against FUSE-T's libfuse3 after one patch: `EUCLEAN` is defined as `EIO` on macOS, causing a duplicate `case` in `fuse2fs.c`. Patch: `spike/patches/e2fsprogs-1.47.4-fuse2fs-macos.patch` (GPL-2, upstream candidate).
- `mke2fs -t ext4` image, mounted rw as normal user: `fuse2fs IMAGE MOUNTPOINT -f -o rw,fakeroot`. 20 MB file in/out with identical checksum, mkdir, rename, Unicode name, symlink, chmod all OK; after unmount `e2fsck -fn` clean (22 files, 28765/49152 blocks).
- Caveats: fuse2fs does not use the journal (warns about corruption on unclean unmount: Pier must unmount gracefully and warn on unplug), `df` shows 0 free space under FUSE-T (statfs not reported), AppleDouble `._*` files again.
### Linux filesystems with no macOS driver found (Homebrew has none, or Linux-only)
XFS, Btrfs, F2FS, ZFS (kext-based OpenZFS on OS X only), LUKS (cryptsetup), BitLocker (dislocker Linux-only), SquashFS mount (squashfuse Linux-only), ifuse (Linux-only formula).
- Read-only fallback that works today: **7-Zip 26 (`7zz`)** lists/extracts ext, NTFS, FAT, HFS, APFS, UDF, ISO, SquashFS, CramFS, QCOW/VMDK/VHD(X), WIM, GPT/MBR images (checked on the ext4 image). Not XFS, Btrfs or F2FS.
- Candidate ways to add the rest later: libfuse ports of read-only drivers built against FUSE-T (e.g. from Linux kernel code is not possible; use userspace libs: btrfs-progs `btrfs restore`, xfs via libxfs-based tools, f2fs-tools `fsck.f2fs`/extract), or Linux VM/Docker (container with kernel) as a heavyweight bridge. Each needs its own spike.

### Android MTP: libmtp installed, NO PHONE ATTACHED
`brew install libmtp libusb`: `mtp-detect` runs and reports "No raw devices found" (libmtp 1.1.23). No Android or MTP device on the USB bus (only hubs, the Cruzer stick and a USB-C AV adapter). Android Studio's `adb` exists at ~/Library/Android/sdk/platform-tools/adb; `adb devices` lists no device. Next: when a phone is attached in File Transfer mode, run `mtp-detect`, `mtp-files`, `mtp-getfile`, `mtp-sendfile`, then try a libmtp-based FUSE driver (simple-mtpfs-style) on FUSE-T, and compare with an FSKit `mtp://` module (needs paid account).

## Android MTP spike, first results (2026-12-18, Pixel 9 Pro over USB, MTP mode)
- The phone enumerates as 18d1:4ee1 with an MTP interface (class 6). macOS's own `ptpcamerad` (Image Capture) holds that interface, and Chrome holds a device user client: as a normal user `mtp-detect` fails with `libusb_claim_interface = -3 (access)`. As root libusb takes the interface over and `mtp-detect` works: device info, vendor extensions microsoft.com and android.com. So Pier's MTP access needs the privileged helper, and it must expect `ptpcamerad` (and Google's Android File Transfer Agent) to be competing.
- No device-control block events were logged for the phone (endpoint security did not block MTP).
- `mtp-folders` (whole-tree listing) hangs for minutes on a phone with a large library: Pier must list one folder at a time (`LIBMTP_Get_Files_And_Folders` with a parent id), never walk the tree.
- Opening a session after the first interrupted run failed with `PTP_ERROR_IO: failed to open session` and a USB reset: likely the phone was locked or a stale session was open. Phone must be unlocked and set to File transfer; the app should say so. Round-trip test tool: `spike/diag/pier-mtp-test.c` (`--write` creates "Pier-test", uploads, downloads, compares, deletes).

### Android spike, update (2026-12-18, later)
- **ADB route works and is robust:** with USB debugging on, `adb` (platform-tools) lists the Pixel and a push/pull round trip succeeded: listed the top-level folders of shared storage (names only), `df` 467 GB total, pushed a 31-byte file to a new folder, pulled it back (contents identical), deleted the folder. No root, no helper, no conflict with macOS (adb talks through its own server, USB or Wi-Fi).
- **MTP via libmtp keeps failing on this Mac:** after the phone's USB mode changed to MTP+ADB (18d1:4ee2) and after replugging, `LIBMTP_Get_First_Device` still hits `PTP_ERROR_IO: failed to open session`, a USB reset, and then stalls or cannot read storage. Hypothesis (not yet proven): macOS's `ptpcamerad` holds an open PTP session on the phone, and an MTP responder allows one session, so libmtp cannot open its own even when root seizes the USB interface. Test to run with the user's OK: stop `ptpcamerad` temporarily (it respawns), retry; and compare with Google's Android File Transfer Agent stopped.
- **Product consequence:** Pier's Android feature should prefer ADB when USB debugging is on, fall back to MTP (needs the helper and a plan for `ptpcamerad`), and tell the user which mode it is using. Both should list one folder at a time.

### MTP retry with ptpcamerad stopped (2026-12-18, Ken approved)
- `launchctl bootout` of `com.apple.ptpcamerad` is refused (SIP: "Operation not permitted while System Integrity Protection is engaged"); a single `kill -9` is not enough because launchd respawns it within seconds. Killing it in a tight loop (every 0.15 s) while running the MTP tool made `LIBMTP_Get_First_Device` succeed: device info and model read, which confirms the contention hypothesis (ptpcamerad's competing session was why `OpenSession` failed).
- A second problem remains: after connecting, `LIBMTP_Get_Storage` fails with `PTP I/O Error 02ff` ("could not get object handles of ffffffff") and libmtp logs a flood of "could not inspect object property description" for a Pixel 9 Pro. libmtp 1.1.23 may be too old for this phone/Android version, or the kill loop disturbs the session. Not resolved.
- Conclusion for the product: do not depend on libmtp. Android support = ADB first (proven), MTP later via a purpose-written client (own PTP/MTP implementation over libusb, or a maintained Go/Rust MTP library) with the helper handling the ptpcamerad fight, and a clear UI note when only MTP is available.
