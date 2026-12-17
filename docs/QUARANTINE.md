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
