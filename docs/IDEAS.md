# Feature ideas (2026-12-18)

Priority for v0.2: (1) safe eject and unplug protection, (2) fake-capacity and speed test, (3) format and repair wizard, (4) IT report export, (5) transfer queue with verification.

## Everyday use
- Safe eject: flush, unmount every Pier mount, "OK to unplug" notice; auto-eject before sleep; warn when a drive without a journal (fuse2fs) is pulled.
- Format and repair wizard (exFAT, FAT32, NTFS, ext4, APFS) with a plain "what will be erased" preview; NTFS hibernation/dirty fixer.
- Transfer manager: queue, resume, checksum verification, speed limit, drag onto the menu-bar icon, Finder Share extension.
- "Make it work on Mac and Windows" assistant: picks the filesystem and explains the trade-offs.
- Clean-for-Windows tool: remove `.DS_Store`, `._*`, `.Trashes`, `.fseventsd`; stop creating them on foreign volumes.
- Disk usage treemap and duplicate finder for external drives.

## Health and trust
- Fake-capacity detector (write/read-back test) and speed test with hints ("USB 2 port, hub in the path").
- SMART via SATA bridges, flash wear hints, "this drive is failing: copy your files now" rescue mode (read-only image with hash, ddrescue-style).
- Device history with trusted/new badges; USB descriptor screening (BadUSB: storage that also claims to be a keyboard).

## Safe mode (quarantine)
- Inspect-only (prototype done), staged write-back, live read/write through Linux for XFS/Btrfs/F2FS/ZFS.
- Official ClamAV database with a controlled update channel; document sanitising (convert to safe PDF); release with the macOS quarantine flag.

## Android and other devices
- ADB (done), wireless ADB pairing, own MTP client, photo import with duplicate detection, folder backup profiles.
- SD cards and cameras (PTP), iPhone photos (libimobiledevice), SMB/SFTP/WebDAV shares in the same UI.

## Security and organisations
- BitLocker and LUKS unlock; encrypted-vault creation for USB sticks.
- IT report export: a one-page, shareable diagnosis ("device X was blocked by policy Y at time Z") and an exception-request template; local audit log of devices and blocked events; admin-configured allow list read from a managed preference.
- Never bypass policy (rule stays).

## Product
- Notarized builds and Sparkle updates once a Developer ID exists, Homebrew cask, more languages, VoiceOver pass, Shortcuts/AppleScript actions, Raycast/Alfred command, opt-in anonymous compatibility database.
