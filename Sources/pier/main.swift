import Foundation
import PierCore

setvbuf(stdout, nil, _IONBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
func flag(_ f: String) -> Bool { args.contains(f) }

if args.first == "-h" || args.first == "--help" || args.first == "help" {
    print("""
    pier diag [--deep] [--json] [--all]   Explain why a USB storage device is (not) usable.
    pier policy                           Show local policies that can affect external storage (read-only).
    pier list                             List USB storage devices.
      --deep   run the read-only SCSI self-check (needs administrator rights, e.g. via sudo)
      --json   machine-readable output (no serial numbers)
      --all    also show layer-by-layer details
    """)
    exit(0)
}

// Helper entry for the app: `pier deep VID PID` prints the deep-probe result as JSON (run with administrator rights).
if args.first == "deep", args.count >= 3, let vid = Int(args[1]), let pid = Int(args[2]) {
    let d = USBStorageDevice(name: "", vendorName: "", vendorID: vid, productID: pid, locationID: 0, speed: "", requestedPowerMA: nil, behindHubs: [], interfaceClass: 8, interfaceProtocol: nil, driverClasses: [], bsdNames: [], mountPoints: [])
    let r = Diagnoser.deepProbe(d)
    print(String(decoding: (try? JSONEncoder().encode(r)) ?? Data("{}".utf8), as: UTF8.self))
    exit(0)
}

func optv(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func humanBytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

switch args.first ?? "" {
case "eject":
    guard args.count > 1 else { print("usage: pier eject DISK   (e.g. disk4)"); exit(2) }
    let r = SafeEject.eject(wholeDisk: args[1]); print(r.message); exit(r.ok ? 0 : 1)
case "test":
    guard args.count > 1 else { print("usage: pier test VOLUME_PATH [--full]  (write-and-verify test of a mounted volume)"); exit(2) }
    guard let r = CapacityTest.run(volume: args[1], fraction: flag("--full") ? 1.0 : 0.02, maxBytes: flag("--full") ? .max : 1 << 30, progress: { p in FileHandle.standardError.write(Data(String(format: "\r%3.0f%%", p * 100).utf8)) }) else { print("\nCould not run the test (is the volume mounted and writable with free space?)."); exit(1) }
    print("\ntested \(humanBytes(r.testedBytes)): write \(Int(r.writeMBps)) MB/s, read \(Int(r.readMBps)) MB/s, bad blocks \(r.badBlocks)/\(r.totalBlocks)\n\(r.verdict)"); exit(r.badBlocks == 0 ? 0 : 1)
case "clean":
    guard args.count > 1 else { print("usage: pier clean PATH [--yes]  (removes .DS_Store, ._ files, .Trashes, .fseventsd ...)"); exit(2) }
    let items = Cleaner.find(in: args[1]); let total = items.reduce(Int64(0)) { $0 + $1.bytes }
    items.prefix(20).forEach { print("  \($0.path)") }; print("\(items.count) item(s), \(humanBytes(total))")
    if flag("--yes") { let r = Cleaner.remove(items); print("removed \(r.removed), failed \(r.failed.count)") } else if !items.isEmpty { print("Run again with --yes to remove them.") }
    exit(0)
case "usage":
    guard args.count > 1 else { print("usage: pier usage PATH"); exit(2) }
    for r in DiskAnalysis.usage(of: args[1]).prefix(15) { print("\(humanBytes(r.bytes))\t\(r.name)") }; exit(0)
case "dupes":
    guard args.count > 1 else { print("usage: pier dupes PATH"); exit(2) }
    let g = DiskAnalysis.duplicates(in: args[1]); g.prefix(20).forEach { print($0.joined(separator: "\n  = ") + "\n") }; print("\(g.count) group(s) of identical files"); exit(0)
case "advise":
    guard args.count > 1, let u = UseCase(rawValue: args[1]) else { print("usage: pier advise \(UseCase.allCases.map { $0.rawValue }.joined(separator: "|")) [--largest-gb N]"); exit(2) }
    let a = FormatAdvisor.advise(use: u, largestFileGB: Double(optv("--largest-gb") ?? "0") ?? 0); print("Recommended: \(FormatAdvisor.name(a.recommended))"); a.reasons.forEach { print(" + \($0)") }; a.warnings.forEach { print(" ! \($0)") }; exit(0)
case "format":
    guard args.count > 1, let t = FormatTarget(rawValue: optv("--fs") ?? "") else { print("usage: pier format DISK --fs \(FormatTarget.allCases.map { $0.rawValue }.joined(separator: "|")) [--label NAME] [--yes]   (erases the whole disk; run with sudo)"); exit(2) }
    let label = optv("--label") ?? "PIER"
    guard let steps = try? FormatEngine.plan(wholeDisk: args[1], target: t, label: label) else { print("Refused: invalid disk name."); exit(1) }
    print(FormatAdvisor.summary(target: t, label: DiskSafety.cleanLabel(label))); steps.forEach { print("  - \($0.description)") }
    if flag("--yes") { let r = FormatEngine.execute(wholeDisk: args[1], target: t, label: label, requireUSB: !(flag("--allow-disk-image") && DiskSafety.isDiskImage(args[1]))); print(r.log); exit(r.ok ? 0 : 1) } else { print("Dry run. Add --yes to erase."); exit(0) }
case "repair":
    guard args.count > 1, let fs = optv("--fs") else { print("usage: pier repair PARTITION --fs ntfs|ext4|exfat|fat32|apfs|hfs [--yes]  (run with sudo)"); exit(2) }
    guard let step = try? RepairEngine.plan(partition: args[1], fs: fs) else { print("Refused: invalid partition name."); exit(1) }
    print(step.description); if flag("--yes") { let r = RepairEngine.execute(partition: args[1], fs: fs, requireUSB: !(flag("--allow-disk-image") && DiskSafety.isDiskImage(args[1]))); print(r.log); exit(r.ok ? 0 : 1) } else { print("Dry run. Add --yes to run it."); exit(0) }
case "copy":
    let positional = args.dropFirst().filter { !$0.hasPrefix("--") && $0 != optv("--limit") }
    guard positional.count >= 2 else { print("usage: pier copy SOURCE... DESTINATION_FOLDER [--no-verify] [--limit MB_PER_SECOND]"); exit(2) }
    let e = TransferEngine(); e.verify = !flag("--no-verify"); e.bytesPerSecondLimit = Int64((Double(optv("--limit") ?? "0") ?? 0) * 1_000_000)
    let r = e.copy(Array(positional.dropLast()), to: positional.last!, progress: { p in FileHandle.standardError.write(Data(String(format: "\r%@ %3.0f%%", p.file, Double(p.bytesDone) / Double(max(p.bytesTotal, 1)) * 100).utf8)) })
    print("\ncopied \(r.copied), skipped \(r.skipped), verified \(humanBytes(r.verifiedBytes)) in \(String(format: "%.1f", r.seconds)) s"); r.failures.forEach { print("FAILED: \($0)") }; exit(r.failures.isEmpty ? 0 : 1)
case "rescue":
    guard args.count > 2 else { print("usage: pier rescue SOURCE_DEVICE_OR_FILE OUTPUT_IMAGE   (raw devices need sudo; the source is only read)"); exit(2) }
    guard let r = Rescue.image(source: args[1], to: args[2], progress: { p in FileHandle.standardError.write(Data(String(format: "\r%3.0f%%", p * 100).utf8)) }) else { print("Could not read the source."); exit(1) }
    print("\nread \(humanBytes(r.bytesRead)), unreadable ranges: \(r.badRanges.count), sha256 \(r.sha256)"); exit(0)
case "vault":
    let sub = args.count > 1 ? args[1] : ""; let pass = ProcessInfo.processInfo.environment["PIER_PASSPHRASE"] ?? (String(cString: getpass("Passphrase: ")))
    do {
        if sub == "create", args.count > 3 { print(try Vault.create(in: args[2], name: args[3], sizeGB: Int(optv("--size-gb") ?? "2") ?? 2, passphrase: pass)) }
        else if sub == "open", args.count > 2 { print(try Vault.open(args[2], passphrase: pass)) }
        else if sub == "close", args.count > 2 { print(Vault.close(args[2]) ? "closed" : "could not close") }
        else { print("usage: pier vault create FOLDER NAME [--size-gb N] | open BUNDLE | close MOUNTPOINT   (passphrase from the prompt or PIER_PASSPHRASE)") }
    } catch { print("error: \(error.localizedDescription)"); exit(1) }; exit(0)
case "network":
    let sema = DispatchSemaphore(value: 0)
    Task.detached { let list = await NetworkScanner.scan(progress: { print($0) })
        for d in list { print("\(d.ip)\t\(d.kind.label)\t(\(d.confidence.rawValue))\t\(d.displayName)\t\(d.vendor ?? "-")\(d.randomizedMAC ? " [private MAC]" : "")\(d.adbConnectPort.map { " [adb connect :\($0)]" } ?? "")\(d.adbPairingPort.map { " [adb pairing :\($0)]" } ?? "")") }
        print("\(list.count) device(s)"); sema.signal() }
    sema.wait(); exit(0)
case "bluetooth":
    // pier bluetooth [paired|scan [SECONDS]]   (scan needs the Bluetooth privacy permission for the app that runs it)
    let sub = args.count > 1 ? args[1] : "paired"
    print("Bluetooth radio: \(BluetoothScanner.radioState())")
    func show(_ l: [BTDevice]) { for d in l { print("\(d.paired ? "paired" : "nearby")\t\(d.transport)\t\(d.kind.label)\t(\(d.confidence.rawValue))\t\(d.name)\t\(d.company ?? "-")\t\(d.rssi.map { "\($0) dBm" } ?? "-")\(d.connected ? "\tconnected" : "")"); if let n = BluetoothClassifier.securityNote(for: d) { print("   note: \(n)") } }; print("\(l.count) device(s)") }
    if sub == "send", args.count > 3 {   // pier bluetooth send ADDRESS FILE   (the phone must be paired with this Mac)
        let opp = BluetoothOPP(); var done = false
        opp.status = { print($0) }; opp.progress = { if $0 >= 1 { print("100%") } }
        opp.send(file: URL(fileURLWithPath: args[3]), to: args[2]) { err in print(err ?? "sent"); done = true }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        exit(0)
    }
    if (sub == "disconnect" || sub == "forget"), args.count > 2 {   // pier bluetooth disconnect|forget ADDRESS
        print((sub == "disconnect" ? BluetoothManage.disconnect(address: args[2]) : BluetoothManage.forget(address: args[2])) ?? "done"); exit(0)
    }
    if sub == "scan" { let sc = BluetoothLiveScan(); sc.log = { print($0) }; show(sc.scan(seconds: Double(args.count > 2 ? args[2] : "10") ?? 10)) } else { show(BluetoothScanner.paired()) }
    exit(0)
case "vmread":
    // pier vmread IMAGE   (scan a disk image in the locked-down mini-VM; the app does the same for a connected drive via the helper)
    guard args.count > 1 else { print("usage: pier vmread IMAGE_FILE [--copy-out DEST_DIR PATH...]"); exit(2) }
    if let i = args.firstIndex(of: "--copy-out"), i + 2 < args.count {
        let dest = URL(fileURLWithPath: args[i + 1]); let paths = Array(args[(i + 2)...])
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        switch VMRead.copyOut(image: args[1], paths: paths, destination: dest) {
        case .success(let r): r.written.forEach { print("copied \($0)") }; r.skipped.forEach { print("skipped \($0)") }; print("\(r.written.count) file(s), \(r.bytes) bytes")
        case .failure(let e): print("error: \(e.localizedDescription)"); exit(1)
        }
        exit(0)
    }
    switch VMRead.scan(image: args[1]) { case .success(let r): print(r.text); case .failure(let e): print("error: \(e.localizedDescription)"); exit(1) }
    exit(0)
case "history":
    for e in DeviceHistory.shared.all() { print("\(e.trusted ? "trusted" : "seen   ")  \(e.name)  first \(e.firstSeen)  \(e.times)x") }; exit(0)
case "events":
    for e in DeviceHistory.shared.events() { print("\(e.time)  \(e.kind)  \(e.device)  \(e.detail)") }; exit(0)
case "report":
    let policy0 = PolicyInspector.inspect(); guard let d = USBScanner.scan().first else { print("No USB storage device found."); exit(1) }
    let md = ITReport.markdown(Diagnoser.diagnose(d, policy: policy0)); if let f = optv("--out") { try? md.write(toFile: f, atomically: true, encoding: .utf8); print("written \(f)") } else { print(md) }; exit(0)
default: break
}

if args.first == "android" {
    // pier android list | ls PATH | pull REMOTE LOCAL | push LOCAL REMOTE   (needs USB debugging; uses adb)
    if args.count > 3, args[1] == "pair" { print(AndroidADB.pair(hostPort: args[2], code: args[3])); exit(0) }
    if args.count > 2, args[1] == "connect" { print(AndroidADB.connect(hostPort: args[2])); exit(0) }
    let devs = AndroidADB.devices()
    guard let d = devs.first(where: { $0.state == .device }) else { print(devs.isEmpty ? "No Android device. Enable USB debugging and connect it." : "Android device found but not authorised: unlock it and tap Allow."); exit(1) }
    switch args.count > 1 ? args[1] : "list" {
    case "ls": for e in AndroidADB.list(d, path: args.count > 2 ? args[2] : "/sdcard") { print("\(e.isDirectory ? "d" : "-") \(e.size)\t\(e.modified)\t\(e.name)") }
    case "import": let r = AndroidImport.run(d, remote: optv("--from") ?? "/sdcard/DCIM/Camera", local: optv("--to") ?? (NSHomeDirectory() + "/Pictures/Pier-Import")); print("imported \(r.imported), already imported \(r.skipped), duplicates dropped \(r.duplicates), failed \(r.failed.count)"); r.failed.forEach { print($0) }
    case "pull": if args.count > 3 { print(AndroidADB.pull(d, remote: args[2], to: args[3]) ?? "ok") }
    case "push": if args.count > 3 { print(AndroidADB.push(d, local: args[2], to: args[3]) ?? "ok") }
    default:
        print("\(d.model) (\(d.transport))"); if let st = AndroidADB.storage(d) { print("storage: \(ByteCountFormatter.string(fromByteCount: st.usedBytes, countStyle: .file)) used of \(ByteCountFormatter.string(fromByteCount: st.totalBytes, countStyle: .file))") }
    }
    exit(0)
}

if args.first == "mount" || args.first == "unmount" {
    // pier mount IMAGE_OR_BSDNAME --fs ntfs|ext --at DIR [--ro] [--name NAME]    pier unmount DIR
    func opt(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    do {
        if args.first == "unmount" { try MountEngine.unmount(args.count > 1 ? args[1] : ""); print("unmounted"); exit(0) }
        guard args.count > 1, let fsName = opt("--fs"), let fs = FSKind(rawValue: fsName), let at = opt("--at") else { print("usage: pier mount SOURCE --fs ntfs|ext --at DIR [--ro] [--name NAME]"); exit(2) }
        let r = try MountEngine.mount(MountRequest(source: args[1], fs: fs, mountPoint: at, readOnly: flag("--ro"), volumeName: opt("--name") ?? "Pier"), policy: PolicyInspector.inspect())
        print("mounted at \(r.mountPoint) (\(r.readOnly ? "read-only" : "read-write"))"); r.notes.forEach { print("note: \($0)") }
    } catch { print("error: \(error.localizedDescription)"); exit(1) }
    exit(0)
}

let policy = PolicyInspector.inspect()
switch args.first ?? "diag" {
case "list":
    for d in USBScanner.scan() { print("\(d.vendorName) \(d.name) [\(String(format: "%04x:%04x", d.vendorID, d.productID))] \(d.speed) \(d.isMounted ? "mounted" : (d.hasMedia ? "disk, not mounted" : "no disk"))") }
case "policy":
    print("MDM enrolled: \(policy.managedByMDM ? "yes" : "no")")
    for i in policy.items { print("- [\(i.effect.rawValue)\(i.verified ? "" : ", inferred")] \(i.finding)  (\(i.source))") }
    if policy.items.isEmpty { print("No storage-related policy found.") }
default:
    let devices = USBScanner.scan()
    if devices.isEmpty { print("No USB storage device found."); exit(0) }
    let all = devices.map { d -> Diagnosis in
        let deep = flag("--deep") ? Diagnoser.deepProbe(d) : nil
        return Diagnoser.diagnose(d, policy: policy, deep: deep)
    }
    if flag("--json") { print(Report.json(all)) } else { for dx in all { print(Report.text(dx, includeLayers: flag("--all") || flag("--deep"))) } }
}
