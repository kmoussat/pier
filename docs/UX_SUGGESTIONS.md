# UI/UX and file explorer suggestions (2026-12-19)

Based on what was seen while testing the app on a Mac, a Pixel 9 Pro (ADB over Wi-Fi), disk images and Bluetooth. Ordered by value for effort. Status of each: S = suggestion only.

## A. One file explorer for every mode (biggest gain)
Today only the Android view has a real browser (places chips, breadcrumbs, filter, sortable table, selection, drag in/out). USB volumes only offer "Open in Finder"; disk images and Bluetooth have no listing. Make the browser a shared component with different back ends:
1. **Android (ADB):** keep; add folder and multi-file drag out, streaming large files (today a drag pre-pulls up to 64 MB to a temp folder), and listing cache with a refresh indicator.
2. **Mounted USB volume (FUSE-T / native):** same browser on the mount point, with Pier-specific columns (hidden `._` files badge, "was changed by macOS" marks), and a "Copy with verification" action next to Download.
3. **Inspect before mount (new, fits Pier's security idea):** show the file tree that the mini-VM already extracts (names, sizes, flags for autorun, disguised names, scripts, malware hits) as a browsable read-only list for a drive or image BEFORE anything is mounted. The VM report only has counts today; adding a listing is small.
4. **Disk images (developer mode):** the same inspect view; mount/unmount as buttons in the toolbar of the browser.
5. **Bluetooth:** no browsing (phones only accept pushes), but a "drop files here to send" zone on the phone's row, and "Send to <phone>" in Finder's Share menu.

## B. Browser behaviour (all modes)
- Keyboard: arrows, Return to open, Cmd-Up for parent, Space for Quick Look, Delete (with confirm), Cmd-A, Cmd-F to focus the filter, type-to-select. Today it is mouse only.
- Selection: rubber-band selection, Shift and Cmd already work; show "n selected, total size".
- Views: list (now) plus icon/gallery view with thumbnails for photos and videos (thumbnails through ADB `screencap`-free approach: pull a small cached copy or read EXIF thumbnail).
- Editable path bar (type or paste a path), recents and favourites, back/forward history per device.
- Two-pane mode: Mac folder on the left, phone or drive on the right; drag between panes or press F5 style "Copy".
- Conflicts: ask "Replace / Skip / Keep both" with apply-to-all; never overwrite silently.
- Delete safety: confirmation plus a "Pier trash" folder on the device for a few days when possible, or at least a clear "this cannot be undone" line (currently confirmation only).
- Sorting by kind and date added; remember sort and view per device.
- Empty and error states: say why a folder is empty (permission, scoped storage on Android 11+ hides `Android/data`), with a one-line fix.

## C. Transfers
- A global transfer panel (menu bar popover and a bottom bar): queue, speed, time left, pause/resume, retry, cancel, "verified" tick after checksum. The engine (`TransferEngine`) already has resume and verification; the UI does not show it for Android.
- Big transfers should warn about the link: Bluetooth is slow (about 1-2 Mbit/s), Wi-Fi ADB depends on the router, USB is best. Offer to switch.
- Keep the Mac awake during a transfer (IOPMAssertion) and notify when done.

## D. Connecting (Wi-Fi, USB, Bluetooth)
- **QR pairing for Android 11+:** show a QR code in Pier; the phone scans it from Developer options > Wireless debugging > Pair device with QR code. No typing of port or code, and it also fixes the "Wireless debugging is not advertised" confusion. (Documented Android feature; not built or tested here.)
- A guided checklist per phone: USB debugging on, Wireless debugging on, same network, authorisation prompt accepted, with live ticks.
- Remember trusted phones and reconnect automatically when they appear on the network.
- Bluetooth: split the list into "Paired" and "Nearby", show battery where reported, rename (local label), and say plainly when a phone is not discoverable ("open the phone's Bluetooth settings").

## E. App structure and onboarding
- **Home overview:** cards for each thing that needs attention (a drive that is blocked, a phone that needs approval, the helper that is off) with one primary button each. Today the first screen is an empty state or the last selection.
- **Setup health page:** helper, FUSE-T, Local Network, Bluetooth permission, Docker or embedded VM, signature database age, each with a status and a fix button. Several of this session's problems (helper after upgrade, missing signature disk) would have been one glance.
- Signature update button for the mini-VM (the 256 MB signature disk currently has to be built by a script).
- Menu bar popover: devices, one-click "Read through mini-VM", "Eject safely", and the last transfer.
- Search across everything connected (name, with the device it lives on).

## F. Consistency, polish, accessibility
- Localisation: the views added late (Bluetooth, Wi-Fi connect, developer mode, Android browser actions) use plain English strings that are not in the fr/es/de string tables; only the earlier screens are translated. Fix before any release.
- Same banner pattern (green, amber, red) for Android and Bluetooth problems as for USB verdicts; "Copy diagnostics" for them too.
- VoiceOver labels on icon-only buttons, larger click targets for the small text buttons ("Send file...", "Forget..."), and consistent button order (primary on the right in dialogs).
- Avoid SwiftUI `List` for dynamic data that updates while scanning: a row failed to draw during the Bluetooth scan; a plain scroll view fixed it. Keep that in mind for the Wi-Fi list.
- Window: remember size and sidebar selection; minimum size that keeps the action bars visible; dark and light mode screenshots in the docs.
- Destructive actions (Forget, Delete, Format) always show the device name and say what cannot be undone.

## G. Bigger ideas
- **Mount the phone as a Finder volume** through FUSE-T and ADB (the phone appears in Finder like a drive; Pier is then only the setup and safety layer). Large, but it is what people expect.
- **Share extension / Services:** "Send to Pixel" from any Finder selection (Wi-Fi ADB first, Bluetooth fallback).
- **Scheduled backup** of the camera folder when the phone is on the home Wi-Fi and charging.
- **Drive health card** (SMART where the bridge allows it) next to the speed and capacity test.
