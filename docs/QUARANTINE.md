# Quarantine mode: a buffer between untrusted USB devices and the Mac (design idea, Ken 2026-12-17)

Most tools mount an unknown USB device straight into the host. Pier could instead treat every new device as untrusted and let it reach the Mac only through a filter.

## Threat model
BadUSB / rubber-ducky devices (a "storage" stick that also presents a keyboard), malware on the filesystem, malicious or malformed filesystem images that exploit a kernel or FUSE driver, autorun-style files, oversized or booby-trapped archives, data exfiltration through hidden partitions.

## Layers (cheapest first)
1. **Descriptor screening (host, unprivileged):** compare the USB descriptors with what the device claims to be. Flag composite devices that add HID/keyboard, CDC/network or unexpected vendor classes. Never needs a mount.
2. **Read-only raw copy:** the privileged helper reads the partition into an image file (read-only, hash recorded). The host never parses an untrusted filesystem; a parser bug hits the sandbox, not macOS.
3. **Sandbox VM:** boot a minimal Linux guest (Apple Virtualization.framework, no network, no shared folders, ephemeral disk) with the image attached read-only. In the guest: filesystem check, mount read-only, malware scan (ClamAV), list file types, detect autorun/executables/archives bombs, produce a report.
4. **One-way release:** only files the user selects, after the report, are copied out through a single-purpose channel (virtio-fs read-only export or an archive on a host path) and are tagged with the macOS quarantine attribute.
5. **Policy awareness:** if a policy on the Mac blocks the device, Pier stops at layer 1 and explains; quarantine mode is NOT a way around device control. Using a VM to reach a device that policy blocks is out of scope on managed Macs unless the organisation approves it.

## Feasibility notes
- Virtualization.framework cannot pass a raw USB device to a guest (it only attaches disk images and emulated USB mass storage), so the image-copy route (layer 2) is the natural fit and is also safer than live pass-through. Live pass-through needs QEMU/UTM-style libusb and detaches the device from macOS.
- A first prototype can run entirely on disk images (no real device): build an image with an eicar test file and a fake autorun, attach to a Linux guest, scan, report. Docker Desktop's Linux VM can stand in for the guest during early experiments.
- Needs: a small signed guest image (kernel + initramfs with fsck tools, ClamAV, 7-Zip), a guest agent, and a report format shared with the diagnostics.

## Why it matters
It turns Pier from "make it mount" into "mount it safely", and the same engine can serve organisations: an approved, auditable way to open external media.

## Can the VM bridge also write to the drive? (question from Ken, 2026-12-18)
Yes, in three ways with different risk. Design choice: default read-only, write-back only on request.
1. **Read-only image route (default):** the guest never touches the device, so nothing can be written back. Safest; right for inspection.
2. **Staged write-back:** the guest sees the image plus a copy-on-write overlay. The user adds or edits files in the guest, reviews the change list, and only then the privileged helper replays those file-level changes onto the real device through a normal, policy-checked mount (never by flashing a modified image over the device, which risks corruption). Good for "put these files on that untrusted drive".
3. **Live read/write through the guest ("Linux as the filesystem driver"):** the guest mounts the real partition read/write and exports it to the host (virtio-fs or NFS over a private link). This would give Pier read/write for filesystems with no macOS driver (XFS, Btrfs, F2FS, ZFS) using the Linux kernel drivers. Costs: it needs the block device handed to the guest (a raw disk node opened by the helper as root, or USB pass-through through QEMU; Apple's Virtualization.framework cannot pass raw USB), slower I/O, the guest must be shut down cleanly before unplugging, and the guest becomes part of the trusted write path (mount it read-only unless the user asks).
Safety rules for any write path: policy-blocked devices are never attached; dirty/hibernated volumes stay read-only; unplug protection (sync and unmount before eject); a journal of what was written.

## Prototype result (2026-12-18): inspect-only quarantine on a disk image
- Files: `Quarantine/Dockerfile` (Alpine + ClamAV + 7-Zip + file + jq), `Quarantine/scan.sh` (guest), `Quarantine/make-test-image.sh` (builds a harmless 32 MB FAT32 test image), `Scripts/quarantine-scan.sh` (host wrapper).
- Guest settings: no network, read-only root, tmpfs work area, all capabilities dropped, no-new-privileges, pids/memory/cpu limits, and **no shared folders**: the image is streamed in on stdin (`docker run -i ... < image`). The image is never mounted, not on the host and not in the guest: 7-Zip parses FAT/NTFS/ext/HFS/APFS/UDF in user space, so a malicious filesystem cannot reach a guest kernel driver, let alone macOS.
- Test image content (harmless, no real malware, no EICAR): README, a random "photo", `autorun.inf`, `invoice.pdf.exe` with an MZ header, `payload.sh`, a file with a custom ClamAV signature (`PIER-TEST-MALWARE-SIGNATURE-0001`), a nested folder.
- Result (JSON report): filesystem detected from raw bytes as fat32; 7 files; autorun.inf 1, double extension 1, executable 1, script 1, signature hit 1; sha256 recorded.
- Lesson: bind-mounting a host folder from Documents makes Docker Desktop trigger a macOS privacy prompt ("Docker would like to access files in your Documents folder") that blocks the container until answered. The stdin design avoids sharing any folder, which is also better for the security model. For large images use `docker cp` into a tmpfs-backed volume or virtio-fs with a dedicated read-only export.
- Not done yet: the official ClamAV signature database (needs a controlled update channel), mounting for Linux-only filesystems (XFS/Btrfs), report UI in the app, stage and live-write modes, USB descriptor screening.

## Read USB through the mini-VM: built (2026-12-19)
- App: device page, Tools card, "Read through mini-VM (safe)". Flow: the privileged helper copies the drive read-only into a temporary image under ~/Library/Caches/Pier/vmread (it refuses internal disks and policy-blocked devices, as for every helper call); the image is streamed into the Docker guest (no network, read-only root, no capabilities, no shared folders); 7-Zip reads the filesystem in user space; ClamAV scans the files; the image is deleted afterwards. The result is a plain-language verdict plus counts and the image SHA-256.
- Command line for images: `pier vmread IMAGE`. Core: `Sources/PierCore/VMRead.swift`. The scripts ship inside Pier.app (Resources/Scripts, Resources/Quarantine).
- Tested: the 32 MB FAT32 test image (7 files, autorun, disguised name, test signature matched, official ClamAV database loaded). Not tested: a real USB drive through the helper (no unblocked drive available; the helper refuses the policy-blocked ones), large drives (the whole device is copied, so it needs free disk space about the size of the drive).
- Needs Docker Desktop; the app says so if it is missing.
- Not a bypass: a drive blocked by a device-control policy is refused before anything is read.

## VM mode and developer mode (2026-12-19)
- Settings > Safety > "VM mode": before Pier mounts a USB drive read/write it first reads the drive read-only into a temporary image and inspects it in the mini-VM. A clean verdict mounts it; anything suspicious (malware match, autorun, disguised file name) asks "Mount anyway?" with "Do not mount" as the default button. If the scan cannot run, the drive is not mounted.
- Settings > Safety > "Developer mode": adds a "Test images" sidebar section. A raw disk image stands in for a device: "Read through mini-VM" and "Mount read/write (FUSE-T)" / Unmount work on it, in the GUI (tested: FAT32 image scanned, NTFS image mounted, a file written and removed, unmounted). This is how Pier's own build can be tested on a managed Mac. It is NOT a way to use a real device that device control blocks: such a device is never read, mounted or attached to a VM by Pier, and developer mode does not change that.
- Launch flags for testing: `--dev-image PATH`, `--open-connect`.

## Mini-VM file explorer and developer-mode banner (2026-12-19)
- The guest now returns a file listing (relative path and size, up to 5000 files) next to the counts. The app shows it as a read-only explorer under the scan result: folder navigation (double-click, breadcrumbs, up), filter, "Only flagged", per-folder file counts and sizes, and flags per file (malware match, autorun, disguised name, program, script, archive). Flags come from names and the malware hit list; content-based detections stay counts only. Available for the embedded VM (the Docker engine does not return a listing). Shown for developer-mode images and in the Tools result sheet of a connected drive.
- Not built (design): copy files OUT of the VM. The safe route is the guest sending the selected files as a tar stream over the console/vsock, with the host unpacking it itself (strip paths, no links, size limits, quarantine flag), never mounting guest-written images. Preview of text/images inside the explorer would use the same channel.
- Developer mode is now unmistakable: an orange "DEVELOPER MODE" bar under the title bar (with "Turn off"), the window title "Pier - Developer Mode", a "DEV" tag next to the menu bar icon, a badge in the menu bar popover and in About. The `--dev-image` launch flag shows the mode for that session only and never changes the saved setting. The orange bar no longer paints behind the window buttons.
