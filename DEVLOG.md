# Pier DEVLOG
Record every step: what, command, result, how to undo. No secrets.

## 2026-12-17
- Repo created locally at ~/Documents/Development/pier (git init, GPL-3.0 LICENSE, README, docs/PLAN.md copied from ~/Documents/MyMac/EXTERNAL_STORAGE_APP_PLAN.md).
- Created public repo https://github.com/kmoussat/pier (gh repo create, GPL-3.0). Undo: `gh repo delete kmoussat/pier` (needs delete_repo scope) and remove the local folder.
- Spike step 1 (read-only): inspected macOS 26 SDK FSKit headers, system filesystem modules, brew availability, attached hardware. Results in docs/SPIKE.md. Nothing installed on the Mac.
- Apple account status asked of screenprobe session: unknown (not read from Xcode/developer.apple.com). Awaiting Ken.
- Spike step 2: built spike/fskit-hello (swiftc, CLT only). Ad-hoc: not discovered. Apple Development signed: amfid -413 "No matching profile found", process killed (137). Free account cannot load FSKit modules. Installed test app to ~/Applications for the test, then removed it and ran `lsregister -u`. Undo: nothing left to undo.
- Spike step 3: brew install autoconf automake libtool; downloaded ntfs-3g 2026.11.30 (sha256 verified) to spike/ntfs3g-src; built ntfsprogs without FUSE; created and tested spike/out/test-ntfs.img; native macOS NTFS mount confirmed read-only (fskit). Undo: brew uninstall autoconf automake libtool (only if nothing else uses them); delete spike/ntfs3g-src.
