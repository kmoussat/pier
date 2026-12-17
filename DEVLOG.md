# Pier DEVLOG
Record every step: what, command, result, how to undo. No secrets.

## 2026-12-17
- Repo created locally at ~/Documents/Development/pier (git init, GPL-3.0 LICENSE, README, docs/PLAN.md copied from ~/Documents/MyMac/EXTERNAL_STORAGE_APP_PLAN.md).
- Created public repo https://github.com/kmoussat/pier (gh repo create, GPL-3.0). Undo: `gh repo delete kmoussat/pier` (needs delete_repo scope) and remove the local folder.
- Spike step 1 (read-only): inspected macOS 26 SDK FSKit headers, system filesystem modules, brew availability, attached hardware. Results in docs/SPIKE.md. Nothing installed on the Mac.
- Apple account status asked of screenprobe session: unknown (not read from Xcode/developer.apple.com). Awaiting Ken.
- Spike step 2: built spike/fskit-hello (swiftc, CLT only). Ad-hoc: not discovered. Apple Development signed: amfid -413 "No matching profile found", process killed (137). Free account cannot load FSKit modules. Installed test app to ~/Applications for the test, then removed it and ran `lsregister -u`. Undo: nothing left to undo.
- Spike step 3: brew install autoconf automake libtool; downloaded ntfs-3g 2026.11.30 (sha256 verified) to spike/ntfs3g-src; built ntfsprogs without FUSE; created and tested spike/out/test-ntfs.img; native macOS NTFS mount confirmed read-only (fskit). Undo: brew uninstall autoconf automake libtool (only if nothing else uses them); delete spike/ntfs3g-src.
- Spike step 4: Ken installed FUSE-T (brew cask, his own terminal, admin password). Built ntfs-3g 2026.11.30 against libfuse-t, mounted test image rw as normal user, verified I/O and checksums, unmounted, removed temp mount dir ~/pier-mnt. NTFS image and logs stay in spike/out (git-ignored). Undo: `brew uninstall --cask fuse-t` (Ken, sudo), delete spike/ntfs3g-src.
- Spike step 5: USB key (SanDisk Cruzer Switch) enumerates but no disk node: blocked. hdiutil test images for exFAT/FAT32/HFS+/APFS/UDF: all writable. brew install e2fsprogs libmtp sevenzip squashfs (libusb dep). Built fuse2fs 1.47.4 on FUSE-T with a 1-line patch; ext4 rw test passed, fsck clean. mtp-detect: no device. Undo: brew uninstall e2fsprogs libmtp sevenzip squashfs; delete spike/e2fs-src; test dirs ~/pier-mnt and ~/pier-ext removed.
- 2026-12-17 22:01 USB key replugged: still no disk node. Device answers SCSI INQUIRY (SanDisk Cruzer Switch rev 1.26) but no IOBlockStorageDevice/IOMedia, i.e. no usable medium reported. Hardware fault or hub issue suspected. Test still TODO with another stick or direct port.
- Diagnostics spike: pier-usb-diag (libusb, descriptors ok, claim needs root), pier-scsi-diag (IOKit SCSITask unsupported without root). See docs/DIAGNOSTICS.md.
- 2026-12-17: registered platform mac-login + bin/sudo-run (see CREDENTIALS_INDEX.md and CLAUDE.md).
- Deep SCSI check via sudo-run (root): stick healthy (16 GB, MBR, FAT32 partition); macOS creates no IOMedia. Suspect: Google Android File Transfer Agent holding the device. Details docs/DIAGNOSTICS.md.
- Quit background USB agent and reset stick as root: no change. Web research done. Managed-Mac policy suspected (not verified). Added a local, private storage knowledge file outside this repo.
- 2026-12-17: built PierCore (scanner, policy inspector, diagnoser), pier CLI, SwiftUI Pier.app, 8 unit tests (swift test), Scripts/build-app.sh. Verified on the SanDisk stick: deep check healthy, verdict 'probably blocked by a policy' (medium).
- 2026-12-18: WD Elements NTFS drive: 'Device is blocked' on mount; unified log shows endpoint device-control block events (also earlier for the stick). PolicyInspector reads the log; 10 tests pass. Decision: no bypass (no VM passthrough, no root FUSE mount of blocked devices) on this managed Mac.
