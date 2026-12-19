# Embedded Linux mini-VM spike (2026-12-19): no Docker needed

Question (Ken): can the mini-VM live inside Pier instead of depending on Docker Desktop?

## Result: yes, on Apple Silicon, with a free account and ad-hoc signing
- Apple's Virtualization.framework (in the CLT SDK) boots a Linux guest from a small Swift program signed ad-hoc with only the `com.apple.security.virtualization` entitlement. No provisioning profile, no paid account, no root. (Verified on macOS 26, Apple Silicon.)
- Guest: Alpine Linux 7.3.9 "virt" kernel + Alpine initramfs, plus one extra cpio archive (7-Zip 24.09, libstdc++, libgcc, our /init) appended to the initramfs. Sizes (bytes): kernel Image and combined initramfs = `38207488 11233552 `.
- The test image (32 MB FAT32, 7 files) is attached as a read-only virtio block device (`VZDiskImageStorageDeviceAttachment(readOnly: true)`). The guest lists it and extracts 7 files with 7-Zip in user space, then powers off. No network device, no shared folders, no Docker. End to end boot + scan took 0.74 s.
- Alpine's arm64 kernel ships as an EFI "zboot" file (header `zimg`, gzip payload). Virtualization.framework refuses it ("Internal Virtualization error"). Fix: extract the gzip payload (offset and size at bytes 8-15) and decompress it to a plain arm64 `Image`.
- virtio_blk is built into this kernel; the initramfs needs `busybox --install -s /bin` before using applets.

## Not done / open
- ClamAV is not in the guest yet (needs its libraries; the Alpine packages can be unpacked the same way). Official signatures would be mounted as a second read-only disk.
- Intel (x86_64) guest not tested: needs an x86_64 kernel and an Intel Mac (or Rosetta-free proof). Virtualization.framework supports Intel Macs, so the design holds in principle, unverified.
- Alpine files were downloaded over HTTPS from the official CDN; their checksums were not verified against a signed index. A product build must verify them (apk signatures or a pinned SHA-256) and cache the pieces in the app bundle (about 35 MB kernel plus a few MB initramfs).
- Real USB path: the helper still makes the read-only image first; a later version can attach the image directly. Policy rule unchanged: a blocked device is never read.
- Files: `spike/vz/vzboot.swift`, `ent.plist`, `guest-init.sh` (downloads, built initramfs and kernel are git-ignored).

## Update, same day: embedded mini-VM integrated (no Docker)
- `Scripts/build-vm-guest.sh` builds the guest (kernel Image, initramfs with 7-Zip, ClamAV, jq, Pier scripts) and a FAT signature disk from the Docker volume (Docker is needed only at build time). Guest scripts: `Quarantine/vm/init`, `Quarantine/vm/scan.sh`.
- `Sources/PierVM` is the small `pier-vm` tool (the only binary with the virtualization entitlement): it boots the guest, attaches the drive image and signature disk read-only, collects the JSON report from the serial console. `VMRead.scan` uses it first and falls back to Docker.
- Result on the 32 MB FAT32 test image through Pier's own code (`pier vmread`): identical verdict to Docker (7 files, autorun, disguised name, test signature matched, official ClamAV database), 12-13 s with the full database loaded, Docker closed.
- Packaging: kernel and initramfs ship in the app (Resources/VM, about 70 MB); the 256 MB signature disk is user data in ~/Library/Application Support/Pier/VM/clamdb.img (not bundled; a signature-update step that builds it without Docker is still to do). Without it the guest scans with the Pier test signature only and says so. Pier-0.3.1.pkg (88 MB) built, not installed.
- Bugs found on the way: Swift treats the serial console's CRLF as one character (split lines on CRLF failed); the guest must sync and wait before power-off or the last lines are lost; Alpine's initramfs has vfat but not ext4 modules (signature disk is FAT); /tmp must exist for ClamAV.
- Still open: Intel guest (x86_64 kernel, untested), pinned checksums for the Alpine downloads, signature update without Docker, the real-USB path through the helper (helper works again; no unblocked drive to test).

## Install test of 0.3.1 (2026-12-19)
- `installer` upgrade 0.3.0 to 0.3.1 succeeded; the bundled `pier-vm` (entitled, ad-hoc) scans the test image from /Applications in 13 s with the official signatures, Docker closed. The app launches.
- Helper after upgrade: the launchd job is gone after the postinstall bootout; `register` recreates it but launchd then kills the new binary (`last exit reason = OS_REASON_CODESIGNING`, signature itself valid on disk). Working theory (unproven): macOS keeps the approval tied to the ad-hoc code hash, so every rebuild or upgrade of an ad-hoc signed helper needs unregister, register and Ken's Login Items toggle. Same thing happened after 0.2.0 to 0.3.0.
- Candidate fix to test: sign app and helper with the stable Apple Development identity in Ken's Keychain (individual certificate, no profile needed for an SMAppService daemon), so the code requirement stays the same across builds.
