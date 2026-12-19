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
