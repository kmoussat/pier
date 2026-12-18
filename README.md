# Pier

Read and write external drives and Android phones on macOS: NTFS, exFAT, FAT32, ext4 and more, plus Android over MTP.

**Status: early development.** The first working piece is the **device diagnostics**: Pier explains, in plain language, why a USB drive does or does not show up, including when a management or security policy on the Mac is the likely reason. File-system drivers and Android transfer are still at the feasibility-spike stage (see `docs/SPIKE.md`, `docs/PLAN.md`).

![Pier main window (demo data)](docs/img/main-window.png)

## What works today
- `pier list`, `pier diag [--deep] [--json] [--all]`, `pier policy`: scan USB mass-storage devices, check each layer (USB bus, port and adapters, device type, macOS storage driver, disk, mount, local policies, optional SCSI self-check) and give one verdict with suggested actions. English and French strings so far.
- `Pier.app` (SwiftUI): the same diagnosis in a window, with "Run deep check" (asks for the administrator password through the system dialog; read-only SCSI queries) and "Copy diagnostics".
- Policy detection is read-only and never tries to bypass anything: it reads mount-control and restriction settings, notes active endpoint-security software that can enforce USB device control, and says so honestly when a policy cannot be read ("probably blocked", not "proven").

## Tools (v0.2)
Safe eject, verified file copy with resume, capacity and speed test, clean-for-Windows, space and duplicate finder, format wizard with a Mac-and-Windows advisor, repair, rescue imaging, encrypted vaults, IT report export, device history and USB behaviour screening. Android: browse and transfer over ADB, photo import with duplicate detection, wireless pairing. Safe mode: inspect an untrusted image in a Linux guest with no network. See `docs/FEATURES.md` for what is tested and what is not built.

## Mounting (early)
`pier mount SOURCE --fs ntfs|ext --at DIR [--ro]` and `pier unmount DIR` mount NTFS (ntfs-3g) and ext2/3/4 (fuse2fs) through FUSE-T. Dirty, hibernated or unrecovered volumes are mounted read-only. Pier refuses to mount any device that a policy on the Mac blocks. The app shows a "Mount read/write" button once the privileged helper is enabled (System Settings > General > Login Items & Extensions).

## Build
Requires the Swift 6 toolchain (Command Line Tools are enough) and `brew install libusb` for the deep check.

    swift build -c release          # CLI at .build/release/pier
    swift test                      # verdict rules
    Scripts/build-deps.sh           # universal libusb, ntfs-3g, fuse2fs from verified sources (once)
    Scripts/build-app.sh            # dist/Pier.app, universal (arm64 + x86_64), ad-hoc signed

An ad-hoc signed app is not notarized: on first launch, right-click it and choose Open.

## Goals
- One friendly Mac app (menu bar plus window) for many filesystems, read and write.
- Safe by default: dirty-volume checks, read-only fallback, clear plain-language messages.
- Android MTP browse and transfer, Finder-integrated.
- Universal binary (Apple Silicon and Intel), localized, accessible.

## Licence
GPL-3.0-or-later. See `LICENSE`.
