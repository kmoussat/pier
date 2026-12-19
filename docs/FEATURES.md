# Feature status (v0.4.0, 2026-12-19)

Legend: DONE = built and tested here (unit tests or a real run); PARTIAL = built, some part untested; NOT DONE = reason given.

| Feature | Status | Where | Tested how |
|---|---|---|---|
| Diagnostics (layers, verdicts, policy detection from log) | DONE | PierCore, `pier diag` | real devices, 10 unit tests |
| USB descriptor screening (BadUSB: storage + keyboard/network) | DONE | `USBStorageDevice.behaviourWarnings`, layer "Device behaviour" | unit tests; no malicious device available |
| Device history, trusted/new badge, local audit log | DONE | `DeviceHistory`, `pier history`, `pier events` | unit tests |
| Organisation allow list (managed preference `AllowedUSBIDs`) | PARTIAL | `OrganisationPolicy` | unit test; not tried with a real MDM profile |
| IT report export + exception-request template | DONE | `ITReport`, `pier report`, app button | unit test, CLI |
| Safe eject (flush, unmount Pier mounts, eject disk) | PARTIAL | `SafeEject`, `pier eject`, app button | guards unit-tested; no unblocked USB disk to eject |
| Capacity and speed test (write/read-back, hints) | DONE | `CapacityTest`, `pier test` | unit test and real run on the internal disk (counterfeit detection needs a real fake drive) |
| Format wizard + "Mac and Windows" advisor | DONE | `FormatAdvisor`, `FormatEngine`, app sheet, `pier format` | exFAT, NTFS, ext4 formatted on an attached disk image; not on a real USB disk |
| Repair (NTFS ntfsfix, ext e2fsck, others diskutil) | DONE | `RepairEngine`, `pier repair` | same disk image |
| Transfer queue with checksum verification, resume, speed limit | DONE | `TransferEngine`, `pier copy`, app "Copy files" and drag-and-drop | unit tests (resume, corrupted partial, skip identical) |
| Clean for Windows | DONE | `Cleaner`, `pier clean`, app button | unit test, CLI |
| Disk usage and duplicate finder | DONE (list view, no treemap) | `DiskAnalysis`, `pier usage`, `pier dupes` | unit test |
| Rescue copy (read-only image, bad-range log, SHA-256) | DONE | `Rescue`, `pier rescue`, helper, app button | unit test on a file; raw device path not run on a failing drive |
| Encrypted vault (AES-256 sparse bundle) | DONE | `Vault`, `pier vault`, app sheet | unit test (create, wrong passphrase, open, close) |
| Android over ADB: browse (back/forward/up, breadcrumbs, places, filter, sortable columns), multi-select, download, delete, send | DONE | `AndroidADB`, app | real Pixel over USB and Wi-Fi; selection, filter (name match), download (to a chosen folder, content verified byte-for-byte), delete (confirmation dialog, file removed from the phone, verified absent after) all and double-click verified by UI test |
| Android drag and drop: Finder to phone, phone to Finder (single item, files up to 64 MB; folders and bigger files use Download) | DONE (single item) | `AndroidDetailView` | `spike/diag/ui-drag-test.sh` with synthetic mouse drags, both directions |
| Wi-Fi scanner: find phones on the LAN, identify by Bonjour/ADB, host name, IEEE vendor, ports; manual address kept | DONE | `NetworkScanner`, `ConnectSheet`, `pier network` | real LAN (router, extender, TV box, a Galaxy phone identified); 7 unit tests |
| Bluetooth: nearby and paired list, live scan, classifier, security notes, pairing, Send file (OPP), Disconnect, Forget | DONE (tested on a Pixel 9 Pro) | `BluetoothScanner`, `BluetoothPairing`, `BluetoothOPP`, `BluetoothManage`, app section | pairing with code comparison (phone-started), OPP send from CLI and from the app button, Forget; large files, diagnostics and file receiving NOT built |
| Android photo import with duplicate detection, folder backup | DONE | `AndroidImport`, `pier android import`, app buttons | real Pixel: 345 screenshots imported (CLI), rerun showed 0 imported/345 already imported/0 duplicates/0 failed; full Camera roll (1059 files, large videos) interrupted by Wi-Fi ADB speed, not a bug |
| Android wireless pairing | PARTIAL | `pier android pair/connect`, app sheet | connect over ADB Wi-Fi tested repeatedly (manual IP:port from the phone's Wireless debugging screen); the in-app pairing-code flow (QR-less 6-digit code) still not run |
| Quarantine inspect (no network, stdin image, 7-Zip) | DONE | `Quarantine/`, `Scripts/quarantine-scan.sh` | test image, official ClamAV database |
| Official ClamAV database, controlled update channel | DONE | `Quarantine/update-db.sh` (separate network container, read-only volume for scanning) | real download and scan |
| Release with macOS quarantine flag | DONE | `Quarantine/release.sh` | test image: flagged file and autorun removed, flag set |
| Mini-VM copy-out (guest extraction, host-side safe write, quarantine flag) | PARTIAL | `VMExtract`, `VMRead.copyOut`, explorer button | CLI and a disk image: single-file copy, folder-row copy (contents copied, no overwrite -> "name (2).txt"), unsafe names refused; Cmd-click multi-select NOT tested (could not hold a modifier key from the available tools); real drive not tested |
| Mini-VM explorer: folders, breadcrumbs, text filter, Only flagged | DONE (disk image) | `VMExplorerView` | filter tested ("readme" shows one file), folder open, Only flagged; multi-select as above |
| Developer Mode: Settings tab with confirmation and what-it-does text | DONE | `DeveloperSettingsTab` | GUI: off by default, Cancel keeps it off, on and off change the window title |
| Helper: format, repair, rescue with policy and USB-only gates | PARTIAL | `PierHelper` | gates tested by refusals; destructive paths tested via the CLI on disk images |
| Languages: English, French, Spanish, German | PARTIAL | `Resources/*.lproj` | core diagnostics fully; app labels partly; not reviewed by native speakers |
| VoiceOver | PARTIAL | labels on key controls | no full pass done |
| Universal (Intel + Apple Silicon) installer | DONE | `Scripts/build-pkg.sh` | Apple Silicon install/upgrade; Intel slice run under Rosetta |

## Not built, and why
- **Stage mode and live read/write through Linux (XFS, Btrfs, F2FS, ZFS):** needs a block device handed to a Linux guest and a file-level write-back path; days of work and real-hardware tests. Design is in `docs/QUARANTINE.md`.
- **BitLocker / LUKS unlock:** no usable macOS tooling (dislocker and cryptsetup are Linux-only); the realistic route is the Linux guest above.
- **Own MTP client, camera (PTP), iPhone photos:** libmtp is unreliable on this Mac/phone pair; iPhone needs libimobiledevice work; each is a project.
- **SMART / flash wear:** only possible through bridge-specific ATA pass-through (needs smartmontools and a SATA bridge); no suitable hardware here.
- **Document sanitising (convert to safe PDF):** needs an office suite inside the guest.
- **Treemap graphics, Shortcuts/AppleScript actions, Raycast/Alfred, Sparkle updates, Homebrew cask, SMB/SFTP shares, opt-in compatibility database:** not started. Sparkle, notarization and the cask need a Developer ID and a hosted release.
