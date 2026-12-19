import Foundation
import PierCore

// Pier privileged helper: runs as root under launchd, talks XPC to the Pier app only.
final class Helper: NSObject, PierHelperProtocol, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: PierHelperProtocol.self)
        c.exportedObject = self
        c.resume()
        return true
    }

    func version(reply: @escaping (String) -> Void) { reply("0.1.2") }

    func deepProbe(vid: Int, pid: Int, reply: @escaping (Data?) -> Void) {
        // Only for a USB mass-storage device that is really present now.
        guard let d = USBScanner.scan().first(where: { $0.vendorID == vid && $0.productID == pid }) else { reply(nil); return }
        reply(try? JSONEncoder().encode(Diagnoser.deepProbe(d)))
    }

    private func diskInfo(_ bsd: String) -> [String: Any]? {
        let r = MountEngine.run("/usr/sbin/diskutil", ["info", "-plist", bsd])
        return (try? PropertyListSerialization.propertyList(from: Data(r.output.utf8), options: [], format: nil)) as? [String: Any]
    }

    func mount(source: String, fs: String, volumeName: String, readOnly: Bool, reply: @escaping (Data?, String?) -> Void) {
        guard source.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil, let kind = FSKind(rawValue: fs) else { reply(nil, "Refused: invalid source or filesystem."); return }
        guard let info = diskInfo(source), (info["Internal"] as? Bool) == false, (info["BusProtocol"] as? String) == "USB" else { reply(nil, "Refused: only external USB disks can be mounted."); return }
        // Defence in depth: never mount what a policy blocked, even if the app forgot to check.
        let policy = PolicyInspector.inspect(checkLog: true, logMinutes: 120)
        if policy.blockedBSDNames.contains(source) || policy.definitelyBlocks { reply(nil, MountError.blockedByPolicy(source).localizedDescription); return }
        let safeName = volumeName.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }.prefix(32)
        let mp = "/Volumes/Pier-" + (safeName.isEmpty ? source : String(safeName))
        do {
            let r = try MountEngine.mount(MountRequest(source: source, fs: kind, mountPoint: mp, readOnly: readOnly, volumeName: String(safeName)), policy: policy)
            let obj: [String: Any] = ["mountPoint": r.mountPoint, "readOnly": r.readOnly, "notes": r.notes]
            reply(try? JSONSerialization.data(withJSONObject: obj), nil)
        } catch { reply(nil, error.localizedDescription) }
    }

    /// Shared gate for destructive or raw operations: external USB disk, and not blocked by policy.
    private func gate(_ bsd: String) -> String? {
        guard DiskSafety.isExternalUSB(bsd) else { return DiskSafety.Refusal.notExternal(bsd).localizedDescription }
        let policy = PolicyInspector.inspect(checkLog: true, logMinutes: 120)
        let whole = SafeEject.wholeDisk(of: bsd)
        let blockedWholes = Set(policy.blockedBSDNames.compactMap { SafeEject.wholeDisk(of: $0) })
        if policy.definitelyBlocks || (whole != nil && blockedWholes.contains(whole!)) { return DiskSafety.Refusal.blocked(bsd).localizedDescription }
        return nil
    }

    func format(wholeDisk: String, target: String, label: String, reply: @escaping (String?, String?) -> Void) {
        guard DiskSafety.isWholeDisk(wholeDisk), let t = FormatTarget(rawValue: target) else { reply(nil, "Refused: invalid disk or filesystem."); return }
        if let e = gate(wholeDisk) { reply(nil, e); return }
        let r = FormatEngine.execute(wholeDisk: wholeDisk, target: t, label: label, requireUSB: true)
        reply(r.log, r.ok ? nil : "Format failed.")
    }

    func repair(partition: String, fs: String, reply: @escaping (String?, String?) -> Void) {
        guard DiskSafety.isPartition(partition) else { reply(nil, "Refused: invalid partition."); return }
        if let e = gate(partition) { reply(nil, e); return }
        let r = RepairEngine.execute(partition: partition, fs: fs, requireUSB: true)
        reply(r.log, r.ok ? nil : "Repair reported a problem.")
    }

    func rescue(source: String, destination: String, reply: @escaping (Data?, String?) -> Void) {
        guard DiskSafety.isWholeDisk(source) || DiskSafety.isPartition(source) else { reply(nil, "Refused: invalid source."); return }
        if let e = gate(source) { reply(nil, e); return }
        // Destination: a new file inside /Users/<someone>/, no symlinks, no "..".
        let url = URL(fileURLWithPath: destination).standardizedFileURL
        guard url.path.hasPrefix("/Users/"), !destination.contains(".."), !FileManager.default.fileExists(atPath: url.path) else { reply(nil, "Refused: the destination must be a new file inside a user folder."); return }
        guard let r = Rescue.image(source: "/dev/r" + source, to: url.path) else { reply(nil, "Could not read the source."); return }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path), let owner = attrs[.ownerAccountID] as? NSNumber { try? FileManager.default.setAttributes([.ownerAccountID: owner], ofItemAtPath: url.path) }
        let obj: [String: Any] = ["bytes": r.bytesRead, "sha256": r.sha256, "badRanges": r.badRanges.map { ["offset": $0.offset, "length": $0.length] }, "seconds": r.seconds]
        reply(try? JSONSerialization.data(withJSONObject: obj), nil)
    }

    func unmount(mountPoint: String, reply: @escaping (String?) -> Void) {
        guard mountPoint.hasPrefix("/Volumes/Pier-"), !mountPoint.contains("..") else { reply("Refused: not a Pier mount."); return }
        do { try MountEngine.unmount(mountPoint); reply(nil) } catch { reply(error.localizedDescription) }
    }
}

let helper = Helper()
let listener = NSXPCListener(machServiceName: pierHelperMachName)
listener.delegate = helper
// Only the Pier app may connect (ad-hoc signing can only check the identifier; tighten with the team ID once a Developer ID exists).
listener.setConnectionCodeSigningRequirement("identifier \"\(pierAppIdentifier)\"")
listener.resume()
RunLoop.main.run()
