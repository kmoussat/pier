# External Storage App for macOS: Plan (draft 1, 2026-12-17)

Status: planning only. Nothing installed, built or published. Facts marked (verify) must be checked on primary sources before design is frozen.

## 1. Goal
One native Mac app that mounts and transfers files to/from external devices in as many filesystems as possible, read AND write: NTFS, exFAT/FAT32, ext2/3/4, XFS, Btrfs, F2FS, UDF, HFS+/APFS, BitLocker volumes, and Android phones over MTP/ADB (plus PTP cameras). Simple enough for a non-technical user, deep enough for power users.

## 2. Landscape (what exists, where the gap is)
- Built in to macOS: APFS, HFS+, FAT32, exFAT (read/write), UDF, ISO9660, NTFS (read-only).
- NTFS write: Paragon NTFS, Tuxera NTFS (paid, kernel/driver); ntfs-3g via macFUSE or FUSE-T (free, rough UX); Mounty (free, toggles the hidden native NTFS write, unsupported by Apple, risky).
- Android MTP: Google's Android File Transfer (abandoned), OpenMTP (free, Electron, own window, no Finder mount), MacDroid (paid, Finder mount), Commander One.
- ext4: Paragon extFS (paid), ext4fuse (read-only), fuse-ext2 (flaky).
- Gap: nobody offers ONE friendly app covering all of it with a Finder-integrated mount, safe defaults and clear status. That is the pitch.

## 3. Key technical decision: how to mount
macOS 15.4+ ships FSKit (user-space filesystem extensions, no kernel extension) (verify current API state on macOS 26). Options:
| Route | Pros | Cons |
|---|---|---|
| FSKit extensions (preferred) | No kext, no reboot, Apple-supported, appears as a real volume | Young API, block-device FS only (good for NTFS/ext4/XFS), MTP is not a block device |
| FUSE-T (no kext, NFS-loopback) | Works today, no Recovery-mode approval | Third-party dependency, performance and edge cases (verify license/redistribution) |
| macFUSE | Mature | Kext/System Extension approval, heavier, license for redistribution (verify) |
| File Provider extension | Good for MTP: shows device in Finder sidebar, on-demand listing | Different semantics (sync-style), not a true mount |
Proposed: FSKit first for block filesystems, File Provider (or FUSE-T fallback) for MTP/ADB. Abstract behind our own `VolumeBackend` protocol so backends can be swapped.

### Filesystem engines (licensing matters)
- NTFS write: ntfs-3g is GPL-2 (commercial license exists via Tuxera). Either (a) ship the whole app GPL/open source, (b) run it as a separate helper process with GPL source offered, or (c) license commercially, or (d) later write our own NTFS driver (Rust, large effort). Decision needed (see section 12).
- ext2/3/4: lwext4 (BSD-style, read/write) or e2fsprogs/fuse2fs (verify license fit).
- exFAT/FAT: use Apple's native driver; we only add repair/format tools.
- XFS, Btrfs, F2FS, ZFS: read-only first (libraries or OpenZFS on OS X for ZFS); write is a stretch goal and labelled experimental.
- BitLocker: dislocker-style unlock (verify), LUKS: cryptsetup (verify) as phase 3.
- MTP: libmtp over libusb, user-space, no driver. ADB: bundled platform-tools `adb` as faster alternative for developer-mode phones. Also detect "phone shows charging only" and tell the user to switch USB mode to File Transfer.
- iPhone: out of scope for v1 (libimobiledevice/ifuse is limited); note as future.

## 4. Architecture
- Swift 6 + SwiftUI app (macOS 14+ minimum, verify 26 target), menu-bar agent plus main window.
- Components: App (UI) | Privileged helper via SMAppService (mount, fsck, format) over XPC | Filesystem extensions (FSKit) | MTP service | Device watcher (DiskArbitration + IOKit) | Transfer engine | CLI `pier` (list, mount, eject, copy) for scripting.
- Transfer engine: queue, parallel copy, resume, verify by checksum, conflict policy (skip/replace/keep both), progress and ETA, retry on unplug, safe cancel.
- Distribution: Developer ID signed + notarized DMG and Homebrew cask. Not the Mac App Store (privileged helper and filesystem extensions do not fit the sandbox). Sparkle for updates.
- No telemetry by default. Local logs with a "Copy diagnostics" button (no secrets, no file names unless the user opts in).

## 5. Features
Core (v1): auto-detect devices; one card per device (name, FS, size, free space, health, read-only/read-write badge); Mount / Unmount / Safe Eject; read-only toggle; drag-and-drop transfer window with queue; Finder integration (sidebar volume, right-click "Copy to device"); notifications.
Safety: warn when NTFS is dirty or Windows Fast Startup left it hibernated (offer repair or mount read-only); never write to a volume flagged unsafe without confirmation; case-sensitivity and illegal-filename mapping warnings; hide/clean `.DS_Store`, `._*`, `.Spotlight-V100`, `.Trashes` on foreign filesystems (setting); unplug-during-copy protection.
Power: format and repair (fsck/chkdsk equivalents), partition view, speed test, disk usage tree, SMART where the bridge allows, disk image mounting, per-device auto-mount rules ("always read-only for this drive"), Shortcuts/AppleScript actions, CLI.
Android: browse, drag-drop, background copy, camera-roll "Import new photos" with duplicate detection, ADB sideload/backup for advanced users.
Later: BitLocker/LUKS, ZFS, network shares (SMB/SFTP/WebDAV) under the same UI, Windows-style "Open with" previews, iOS.

## 6. UX and UI
Principles: one screen, zero jargon, safe by default, always show what is happening.
- Menu-bar popover: list of connected devices with state dot, free-space bar, Eject button. Plug in a drive: a notification "SanDisk 1 TB (NTFS) mounted, read and write".
- Main window: sidebar (Devices, Transfers, History), content area (device card, file browser, drop zone), bottom status strip (speed, queue).
- First-run onboarding (3 steps): what the app does; grant the needed approvals with a guided checklist (extension in System Settings, Full Disk Access if needed) that checks and ticks each item live; pick language and default behaviour.
- Plain-language states and errors with one clear action button ("This drive was not shut down properly by Windows. Repair it / Open read-only").
- Accessibility: full VoiceOver labels, keyboard navigation, Dynamic Type, reduce motion, high-contrast, colour never the only signal. RTL layout tested.
- Light/dark and system accent colour; native controls (no Electron look).

## 7. Settings (tabs)
General (launch at login, menu-bar icon, dock icon, language override, notifications) | Devices (auto-mount, default read-only, per-device rules, hide system files) | Transfers (parallel copies, verify checksums, conflict default, keep partial files, bandwidth limit) | Filesystems (enable/disable each driver, NTFS engine choice, experimental toggles) | Android (MTP/ADB mode, camera-import folder, notification when phone connects) | Advanced (logging level, diagnostics export, reset, CLI install) | Updates | Privacy (confirms nothing is sent).
About: icon, name, version/build, licence summary, open-source credits (ntfs-3g, libmtp, etc. with licences, required), website, support, "Copy diagnostics", acknowledgements, "What's new".

## 8. Localisation
- Swift String Catalogs (`.xcstrings`), no hard-coded strings, plurals and formats via system APIs, pseudo-localisation test builds.
- Launch set (about 20): English, French, German, Spanish, Portuguese (Brazil), Italian, Dutch, Polish, Turkish, Russian, Ukrainian, Arabic (RTL), Hebrew (RTL), Simplified Chinese, Traditional Chinese, Japanese, Korean, Hindi, Indonesian, Vietnamese. Second wave: Swedish, Czech, Greek, Thai, Romanian, Hungarian, Afrikaans.
- Process: English source, machine draft, human review for the top 8; community translation (Crowdin or Weblate) once public. Store screenshots per language.

## 9. Name ideas (all need trademark, domain and App/GitHub name checks)
Theme: things that dock, moor or ferry data.
1. **Pier** (recommended): short, memorable, "devices dock at the pier"; CLI `pier`. Likely crowded; check.
2. **Quay** (pronounced "key"): same idea, more distinctive, pronunciation hurdle.
3. **Berth**: a place a ship docks; friendly. 
4. **Dockhand**: playful, says what it does.
5. **Ferrix / Ferry**: data carried across filesystems.
6. **Tether**, **Mooring**, **Harbor**, **Wharf**, **Portside**.
7. Descriptive fallbacks: **OpenVolume**, **AnyDrive**, **MountAny**.
Tagline ideas: "Every drive, both ways." / "Plug in anything. It just works."

## 10. Logo concepts
- A: stylised pier/dock seen from above: three parallel planks forming a rounded square with one plank extending as a "plug" tab. Colour: deep teal to cyan gradient, white mark.
- B: anchor whose shank is a USB-style connector. Reads as "dock" and "connect".
- C: two arrows forming a bidirectional ring around a drive (read/write), minimal, works at 16 px.
- Menu-bar template icon: monochrome outline of the pier/plug, with a small dot overlay for activity and a lock badge for read-only.
- Deliverables: SVG master, macOS icon (squircle, 1024 px, dark/tinted variants for macOS 26), menu-bar template PDF, social/web variants. Vector only, no emoji (per global rule). Draw in SVG; we can iterate in this repo.

## 11. Roadmap
- Phase 0 (1-2 weeks): validate FSKit on macOS 26 with a toy block FS; test FUSE-T/macFUSE and libmtp on real hardware; legal review of ntfs-3g licensing; pick name; decide licence/business model.
- Phase 1 MVP (6-8 weeks): menu-bar app, device list, mount/eject, NTFS read/write, exFAT/FAT repair, MTP browse and transfer, transfer queue, English + 3 languages.
- Phase 2: ext4 rw, XFS/Btrfs/F2FS read, BitLocker, format/repair, CLI, auto-mount rules, full localisation, notarized public beta.
- Phase 3: LUKS, ZFS, ADB tools, Shortcuts, network shares, iOS exploration.
- Test matrix: Apple Silicon and Intel (if supported), macOS 14/15/26, USB-A/C hubs, SD readers, 5+ Android brands (Pixel, Samsung, Xiaomi, OnePlus, Motorola), NTFS from Windows 10/11 with Fast Startup, drives over 2 TB, 4Kn drives, unplug-during-write, sleep/wake, power loss.

## 12. Risks and open decisions
1. Licence and business model: open source GPL (free, donations, Homebrew) vs paid closed (needs commercial NTFS engine licence). Recommendation: open core under GPL with a paid signed "Pro" build later, if wanted.
2. Data safety: write support to foreign filesystems can corrupt data. Mitigate with fsck-before-mount, dirty-flag checks, read-only default for unknown states, big "experimental" labels, and tests with disposable images first.
3. Apple platform changes: FSKit is new; keep the backend abstraction and a FUSE-T fallback.
4. MTP quirks differ per vendor; budget real-device testing.
5. Name and trademark clearance.
6. Support scope: minimum macOS version and Intel support.

## 13. Other suggestions
- Disk-image-first testing harness (loop-mounted NTFS/ext4/XFS images in CI) so filesystem code is tested without real drives.
- "Rescue mode": mount a damaged drive read-only and copy files out, with a clone-to-image option.
- Duplicate finder and "free up phone space" after import.
- Sidecar website with a compatibility table (device/FS verified) generated from user diagnostics (opt-in).
- Keep a DEVLOG and a TOOLS_REGISTRY from day one (global document-everything rule); public repo like AutoYes/Glance, Homebrew cask via the planned personal tap.

## 14. Development and release workflow (Ken, 2026-12-17)
- Development is local on this Mac, in `~/Documents/Development/<appname>` (same place as eyesec-3dps). Git repo on GitHub under the `kmoussat` account (public or private: Ken decides; follows the AutoYes/Glance/Chess pattern). The repo is NOT created until Ken approves the name.
- Repo layout: `App/` (SwiftUI), `Helper/` (privileged helper), `Extensions/` (FSKit, File Provider), `Core/` (transfer engine, MTP), `CLI/`, `Resources/` (xcstrings, icons), `Scripts/`, `Docs/`, `DEVLOG.md`, `TOOLS_REGISTRY.md`, `LICENSE`, `THIRD_PARTY_LICENSES.md`.
- Release script `Scripts/release.sh` (modelled on the Chess release script): clean build (Release, universal arm64+x86_64 if Intel is kept), sign app, helper and extensions with a Developer ID Application certificate (hardened runtime), build the installer with `pkgbuild` (component packages for app, helper, CLI) and `productbuild` (distribution.xml: welcome, licence, readme, install location /Applications, optional CLI), sign it with a Developer ID Installer certificate, notarize with `notarytool` (keychain profile, credentials only in Keychain via `cred`/notarytool store, never in files), staple, verify with `spctl` and `pkgutil --check-signature`, write SHA-256, then `gh release create` with the .pkg attached (only when Ken says release).
- Installer behaviour: postinstall registers the helper (SMAppService on first launch), opens onboarding for the extension approval in System Settings; an uninstall script/Uninstaller removes app, helper, extensions, LaunchAgents and caches, keeping user settings unless asked. The .pkg also feeds a Homebrew cask later.
- Prerequisite to check before building: Apple Developer Program membership and the two Developer ID certificates (Application and Installer) in the login Keychain. FSKit extension entitlements may need Apple approval (verify). Without a paid account only ad-hoc local builds are possible, and extensions will not load for other users.
- Versioning: semantic versions, CHANGELOG, tags `vX.Y.Z`, DEVLOG entry per step.

## 15. Decisions (Ken, 2026-12-17)
- Licence: open source (GPL-compatible; allows ntfs-3g). Name: **Pier**. Intel Macs kept (universal arm64+x86_64). Repo: public, `kmoussat/pier` (to be created on Ken's go-ahead).
- Signing finding: no Developer ID certificate exists on this Mac; Glance, AutoYes and pCloud all ship ad-hoc signed, un-notarized .pkg files (template: ~/Documents/MyMac/Glance/build.sh). Shared context created: `~/.claude/shared/MAC_APP_RELEASE_CONTEXT.md` (pointer added to global CLAUDE.md).
- Impact on Pier: FSKit modules, File Provider extensions and privileged helpers need real Apple signing and entitlements to load on other Macs. Plan: Phase 0/1 uses the free route (ad-hoc signed app + FUSE-T user-space mounts + libmtp, which need no restricted entitlements) so we can build and test on this Mac now; the FSKit/File Provider route and notarized .pkg are unlocked by an Apple Developer Program membership (Ken to decide, about 99 USD/year, verify). Public README documents first-launch steps until then.
