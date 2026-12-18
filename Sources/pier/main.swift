import Foundation
import PierCore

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

if args.first == "android" {
    // pier android list | ls PATH | pull REMOTE LOCAL | push LOCAL REMOTE   (needs USB debugging; uses adb)
    let devs = AndroidADB.devices()
    guard let d = devs.first(where: { $0.state == .device }) else { print(devs.isEmpty ? "No Android device. Enable USB debugging and connect it." : "Android device found but not authorised: unlock it and tap Allow."); exit(1) }
    switch args.count > 1 ? args[1] : "list" {
    case "ls": for e in AndroidADB.list(d, path: args.count > 2 ? args[2] : "/sdcard") { print("\(e.isDirectory ? "d" : "-") \(e.size)\t\(e.modified)\t\(e.name)") }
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
