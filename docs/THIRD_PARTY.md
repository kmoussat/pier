# Third-party software bundled or used by Pier

| Component | Version | Licence | How Pier uses it | Source |
|---|---|---|---|---|
| ntfs-3g (+ ntfsfix, mkntfs, libntfs-3g) | 2026.11.30 | GPL-2.0-or-later (tools), LGPL-2.0-or-later (library) | NTFS read/write through FUSE-T | https://github.com/tuxera/ntfs-3g (tag 2026.11.30, sha256 3a86ffaac5a10aa7f432de43b30be25777c233ec3108d1b2787ca004f7a467d3) |
| e2fsprogs (fuse2fs, e2fsck, mke2fs) | 1.47.4 | GPL-2.0 (these programs) | ext2/3/4 read/write and checking | https://downloads.sourceforge.net/project/e2fsprogs/e2fsprogs/v1.47.4/e2fsprogs-1.47.4.tar.gz (sha256 2cec05f3...c5da); our change: `spike/patches/e2fsprogs-1.47.4-fuse2fs-macos.patch` (macOS errno clash) |
| libusb | 1.0.30 | LGPL-2.1 | Read-only SCSI self-check (statically linked) | https://github.com/libusb/libusb (v1.0.30, sha256 fea36f34...baf) |
| FUSE-T | 1.2.9 (user-installed) | see https://www.fuse-t.org | Kext-less FUSE layer; Pier does not bundle it (`brew install --cask fuse-t`) | https://github.com/macos-fuse-t/fuse-t |

`Scripts/build-deps.sh` rebuilds all bundled binaries (universal arm64 + x86_64) from those exact tarballs, verifying the checksums. Pier itself is GPL-3.0-or-later, which is compatible with GPL-2.0-or-later components; the GPL-2.0-only e2fsprogs tools run as separate programs (aggregation), and their source and patch are provided here.

Quarantine guest (Docker image built from `Quarantine/Dockerfile`, not bundled in the app): Alpine Linux, ClamAV (GPL-2.0, signatures under the ClamAV licence, downloaded by `Quarantine/update-db.sh`), 7-Zip (LGPL, unRAR restriction), mtools, dosfstools, jq, file.
