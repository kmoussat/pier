# Pier DEVLOG
Record every step: what, command, result, how to undo. No secrets.

## 2026-12-17
- Repo created locally at ~/Documents/Development/pier (git init, GPL-3.0 LICENSE, README, docs/PLAN.md copied from ~/Documents/MyMac/EXTERNAL_STORAGE_APP_PLAN.md).
- Created public repo https://github.com/kmoussat/pier (gh repo create, GPL-3.0). Undo: `gh repo delete kmoussat/pier` (needs delete_repo scope) and remove the local folder.
- Spike step 1 (read-only): inspected macOS 26 SDK FSKit headers, system filesystem modules, brew availability, attached hardware. Results in docs/SPIKE.md. Nothing installed on the Mac.
- Apple account status asked of screenprobe session: unknown (not read from Xcode/developer.apple.com). Awaiting Ken.
- Spike step 2: built spike/fskit-hello (swiftc, CLT only). Ad-hoc: not discovered. Apple Development signed: amfid -413 "No matching profile found", process killed (137). Free account cannot load FSKit modules. Installed test app to ~/Applications for the test, then removed it and ran `lsregister -u`. Undo: nothing left to undo.
