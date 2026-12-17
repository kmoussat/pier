# Pier: "Why is my drive not showing up?" diagnostic ladder

Idea (Ken, 2026-12-17): macOS silently ignores some USB storage with no explanation, and this recurs. Pier should find the failing layer and say so in plain language. Prototype tools live in `spike/diag/` (read-only, no writes to any device).

## Layers and how to inspect each (macOS)
| Layer | Question | Tool / API | Needs root? |
|---|---|---|---|
| 1 Port and power | Does the Mac see the device on the bus? Speed? Power drawn vs allowed? | `ioreg -p IOUSB`, `system_profiler SPUSBHostDataType`, IOKit USB notifications | no |
| 2 Hub / adapter path | Is it behind a dock or hub? Which port? | same (location ID tree) | no |
| 3 USB descriptors | Correct class (8 = mass storage), protocol (0x50 Bulk-Only, 0x62 UASP), endpoints, bMaxPower | libusb `pier-usb-diag` (open + descriptors + GET_STATUS + GET MAX LUN) | no |
| 4 Driver binding | Did Apple's mass-storage driver attach? (`IOUSBMassStorageDriver`, `IOSCSILogicalUnitNub`) | ioreg tree | no |
| 5 SCSI | Does it answer INQUIRY / TEST UNIT READY / READ CAPACITY? Sense key/ASC/ASCQ tell why (e.g. 02/3A medium not present, 03 medium error, 04 hardware error) | claim the interface with libusb and send Bulk-Only SCSI (tool does this; macOS refuses without root: `LIBUSB_ERROR_ACCESS`) or IOKit SCSITaskUserClient (returned kIOReturnUnsupported without root) | yes (Pier's privileged helper) |
| 6 Media / partition map | Is there a GPT/MBR, which filesystem? | `diskutil list`, read first sectors | yes for raw |
| 7 Filesystem | Recognised? Dirty? Hibernated NTFS? | `fsck`-style read-only probes (ntfsfix -n, e2fsck -n) | yes for raw |
| 8 Mount | Did DiskArbitration mount it, read-only? | `diskutil info`, `mount` | no |
Also check the unified log around the plug-in time (`log show` for diskarbitrationd, IOUSBMassStorage, kernel) and the macOS "Allow accessories to connect" (Apple Silicon) setting.

## First real case (SanDisk Cruzer Switch 0781:5572, 2026-12-17)
- Layers 1-3 OK: enumerated at USB 2.0 high speed (480 Mb/s), behind the multiport AV adapter's hub, 200 mA requested (1 W allocated), config valid, interface 8/6/80 (Bulk-Only SCSI), device GET_STATUS ok, GET MAX LUN ok (1 LUN).
- Layer 4: Apple mass-storage nubs attached, `IOSCSILogicalUnitNub` present and INQUIRY data readable by the OS ("SanDisk Cruzer Switch 1.26"), but `IOSCSIPeripheralDeviceType00` never started, so no `IOBlockStorageDevice`/`IOMedia` exists. macOS reports no error to the user.
- Layer 5: not reachable without root (claim interface: `LIBUSB_ERROR_ACCESS`; SCSITaskUserClient: `0xe00002c7` unsupported). Decisive next step: run `sudo spike/diag/pier-usb-diag` (read-only SCSI) to get the sense data, or try another port/stick.
- Hypothesis: media not ready or medium failure on the stick, rather than a USB-level problem.

## Design notes for Pier
- Unprivileged part runs in the app (layers 1-4, 8); privileged helper does layers 5-7 on demand, read-only, with an explicit "Run deep check" button and a clear explanation.
- Output: one plain sentence ("The stick answers USB but reports no storage: it may be faulty. Try another port.") plus an expandable technical report and "Copy diagnostics" (no serial numbers by default).
- Known cause table keyed on SCSI sense and USB facts: no medium, medium error, hub power starvation, UAS quirks, accessory-security block, locked BitLocker, unsupported filesystem.

## Result of the deep check (2026-12-17, run as root via sudo-run, read-only commands)
- Seizing the interface works as root once `libusb_detach_kernel_driver` is called first (plain claim fails with LIBUSB_ERROR_ACCESS). IOKit SCSITaskUserClient stays `kIOReturnUnsupported` even as root, so libusb Bulk-Only SCSI is the working low-level route.
- SCSI answers, all passed: TEST UNIT READY good; INQUIRY "SanDisk Cruzer Switch 1.26", removable; REQUEST SENSE no error (key 0, ASC 0, ASCQ 0); READ CAPACITY: 31,266,816 sectors x 512 = 16.01 GB; READ(10) of LBA0: valid MBR (0x55AA), one bootable partition type 0x0C (FAT32 LBA) starting LBA 2048, no GPT.
- Conclusion: **the stick is healthy**. The fault is on the macOS side: the device never gets an IOMedia / disk node.
- After a USB port reset (`pier-usb-reset 0781 5572`, root) macOS re-probed the device and this time created `IOBlockStorageServices` and `IOBlockStorageDriver` and read about 38 KB (the partition map) with 0 errors, but still published no IOMedia, so no disk appears.
- Suspect found: the process list shows Google's **Android File Transfer Agent** (pid 1630, running about 37 hours, started automatically) and Google Chrome both hold `AppleUSBHostDeviceUserClient` connections to this device. The AFT agent opens every USB device to look for Android phones. Possible interference not yet proven. Relevant for Pier's Android work: Pier must detect this agent and offer to quit/disable it, otherwise MTP access to phones will collide with it.
- Next experiments (need Ken's OK because they stop a program Ken runs): quit Android File Transfer Agent, replug or reset the stick, and see whether the disk appears. Alternative: test the stick on another Mac or with a Linux VM to confirm it is macOS-specific.

## Update 2026-12-17 (later): background USB agent ruled out, managed-Mac policy is the lead
- Quit Google's Android File Transfer Agent (a background process that opens USB devices) and reset the stick as root: still no disk node. The agent is not the cause.
- Web research: no Apple-acknowledged macOS 26 mass-storage bug. Community reports point to the Apple Silicon "Allow accessories to connect" setting, hubs/adapters, and third-party endpoint-security or MDM "device control" policies that block USB storage.
- The test Mac is managed by an organisation (MDM plus endpoint-security software). Policy contents were not read or altered. Best remaining test: plug the same stick into an unmanaged Mac (a healthy stick should mount as FAT32).
- Pier implication: when a healthy device is visible on USB and answers SCSI but gets no disk node, the diagnostic should list "blocked by an endpoint-security or MDM policy" as a candidate and must never try to bypass it.

## Implementation (2026-12-17): `PierCore`, `pier` CLI, `Pier.app`
- `USBScanner` (IOKit, unprivileged): finds USB devices whose own interface is class 8 (mass storage), then walks the storage stack below it: transport driver (`IOUSBMassStorageDriver` or UAS), `IOSCSILogicalUnitNub`, `IOBlockStorageDriver`, `IOMedia` (BSD names), and compares BSD names with the mount table.
- `PolicyInspector` (read-only): MDM enrolment; `com.apple.systemuiserver` mount-controls and `com.apple.applicationaccess` storage/USB keys under /Library/Managed Preferences (an empty mount-control array means no restriction); endpoint-security system extensions matched against a table of products that can enforce USB device control (inferred, never proven); whether the declarative disk-management service is active (inferred, informational). The declarative disk-management store itself is protected and cannot be read.
- `Diagnoser`: eight checks plus a verdict. Verified blocking value gives "blocked by a policy" (high confidence). A healthy device (deep check OK) with no disk, while device-control-capable software is active, gives "probably blocked by a policy" (medium). Otherwise the verdict points at the device, the port, or macOS, and always suggests testing on an unmanaged Mac.
- Deep check (`CDeepProbe`, libusb Bulk-Only SCSI): TEST UNIT READY, INQUIRY, READ CAPACITY, READ(10) of LBA 0-1, MODE SENSE, REQUEST SENSE. Read-only. Needs administrator rights; the app uses the system password dialog (osascript) and a bundled helper, a later release should use an SMAppService privileged helper.
- Why a policy cannot be proven locally: third-party device-control policies are held inside the security product, and the macOS 15 declarative disk-management setting is stored in a protected database. Pier therefore reports "verified" only for values it reads directly, and labels everything else as inferred.
- Known gaps: arm64 only (a universal build needs an x86_64 libusb), no localization beyond en/fr, deep check not yet a privileged helper, no file-system or Android modules yet.

## Update 2026-12-18: policy confirmed from the system log, and why Pier will not work around it
- A second drive (NTFS) on the same Mac got a disk but `diskutil mount` failed with "Device is blocked", and the system log at that moment contained the security agent's own "Blocked the device ..." / "An external device was blocked." lines. Earlier "blocked" lines for another volume matched the first stick: the agent blocks and removes the volume within seconds of it appearing, so a snapshot of the registry can show no disk at all even though one briefly existed.
- Pier's `PolicyInspector.blockEvents` now reads the unified log (`category` containing `device_control`, message containing "Blocked the device" or "device was blocked") and the diagnoser reports "blocked by a policy" with high confidence when the logged BSD name matches the device, "probably blocked" when block events were logged for other devices recently.
- Design rule: a device that policy blocks is never mounted by Pier (no raw-device mounting, no VM pass-through tricks). The correct fix is an approved exception from the organisation's IT/security team, or using the device on an unmanaged computer.
