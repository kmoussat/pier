import Foundation

public struct PlannedStep: Sendable { public var tool: String; public var args: [String]; public var description: String }

public enum DiskSafety {
    public enum Refusal: Error, LocalizedError, Sendable {
        case invalidName(String), notExternal(String), blocked(String)
        public var errorDescription: String? {
            switch self {
            case .invalidName(let n): return "Refused: \(n) is not a valid disk name."
            case .notExternal(let n): return "Refused: \(n) is not an external USB disk."
            case .blocked(let n): return "Refused: a policy on this Mac blocks \(n). Pier does not work around policies."
            }
        }
    }
    public static func isWholeDisk(_ n: String) -> Bool { n.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil }
    public static func isPartition(_ n: String) -> Bool { n.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil }
    public static func cleanLabel(_ s: String, max: Int = 11) -> String {
        let f = s.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }; return String(f.prefix(max)).isEmpty ? "PIER" : String(f.prefix(max))
    }
    /// true for disks backed by a disk image (hdiutil). Lets the destructive tools be tested safely without a real drive.
    public static func isDiskImage(_ bsd: String) -> Bool {
        let r = MountEngine.run("/usr/sbin/diskutil", ["info", "-plist", bsd])
        guard let d = (try? PropertyListSerialization.propertyList(from: Data(r.output.utf8), options: [], format: nil)) as? [String: Any] else { return false }
        return (d["BusProtocol"] as? String) == "Disk Image"
    }
    /// true only for physical, external, USB-attached disks (disk images and internal disks return false).
    public static func isExternalUSB(_ bsd: String) -> Bool {
        let r = MountEngine.run("/usr/sbin/diskutil", ["info", "-plist", bsd])
        guard let d = (try? PropertyListSerialization.propertyList(from: Data(r.output.utf8), options: [], format: nil)) as? [String: Any] else { return false }
        return (d["Internal"] as? Bool) == false && (d["BusProtocol"] as? String) == "USB"
    }
}

public enum FormatEngine {
    /// What will run, without running it. The label is sanitised; NTFS and ext4 first create an exFAT/MBR layout, then re-make the partition.
    public static func plan(wholeDisk: String, target: FormatTarget, label: String) throws -> [PlannedStep] {
        guard DiskSafety.isWholeDisk(wholeDisk) else { throw DiskSafety.Refusal.invalidName(wholeDisk) }
        let l = DiskSafety.cleanLabel(label, max: target == .fat32 ? 11 : 15)
        let part = wholeDisk + "s1"
        func erase(_ fs: String, _ scheme: String) -> PlannedStep { PlannedStep(tool: "/usr/sbin/diskutil", args: ["eraseDisk", fs, l, scheme, wholeDisk], description: "Erase \(wholeDisk) and create a \(fs) volume named \(l)") }
        switch target {
        case .exfat: return [erase("ExFAT", "MBR")]
        case .fat32: return [erase("MS-DOS FAT32", "MBR")]
        case .apfs: return [erase("APFS", "GPT")]
        case .hfsplus: return [erase("JHFS+", "GPT")]
        case .ntfs:
            return [erase("ExFAT", "MBR"), PlannedStep(tool: "/usr/sbin/diskutil", args: ["unmountDisk", wholeDisk], description: "Unmount the new volume"),
                    PlannedStep(tool: "mkntfs", args: ["-F", "-Q", "-L", l, "/dev/" + part], description: "Make an NTFS filesystem on \(part)")]
        case .ext4:
            return [erase("ExFAT", "MBR"), PlannedStep(tool: "/usr/sbin/diskutil", args: ["unmountDisk", wholeDisk], description: "Unmount the new volume"),
                    PlannedStep(tool: "mke2fs", args: ["-q", "-t", "ext4", "-L", l.lowercased(), "/dev/" + part], description: "Make an ext4 filesystem on \(part)")]
        }
    }

    /// Runs the plan. `requireUSB` is true in production (the helper); tests pass false to use an attached disk image.
    public static func execute(wholeDisk: String, target: FormatTarget, label: String, requireUSB: Bool = true) -> (ok: Bool, log: String) {
        guard DiskSafety.isWholeDisk(wholeDisk) else { return (false, DiskSafety.Refusal.invalidName(wholeDisk).localizedDescription) }
        if requireUSB && !DiskSafety.isExternalUSB(wholeDisk) { return (false, DiskSafety.Refusal.notExternal(wholeDisk).localizedDescription) }
        guard let steps = try? plan(wholeDisk: wholeDisk, target: target, label: label) else { return (false, "Could not plan the format.") }
        var log = ""
        for s in steps {
            var tool = s.tool
            if !tool.hasPrefix("/") { guard let t = MountEngine.tool(tool) else { return (false, log + "Tool \(tool) not found.") }; tool = t }
            let r = MountEngine.run(tool, s.args); log += "$ \(s.description)\n" + r.output
            if r.status != 0 { return (false, log + "\nStopped: step failed.") }
        }
        return (true, log)
    }
}

public enum RepairEngine {
    public static func plan(partition: String, fs: String) throws -> PlannedStep {
        guard DiskSafety.isPartition(partition) else { throw DiskSafety.Refusal.invalidName(partition) }
        switch fs.lowercased() {
        case "ntfs": return PlannedStep(tool: "ntfsfix", args: ["-d", "/dev/" + partition], description: "Clear the NTFS dirty flag if the volume is consistent (does not replace Windows chkdsk)")
        case "ext", "ext4", "ext3", "ext2": return PlannedStep(tool: "e2fsck", args: ["-f", "-p", "/dev/" + partition], description: "Check and repair the ext filesystem automatically")
        default: return PlannedStep(tool: "/usr/sbin/diskutil", args: ["repairVolume", partition], description: "Check and repair the volume with macOS tools")
        }
    }
    public static func execute(partition: String, fs: String, requireUSB: Bool = true) -> (ok: Bool, log: String) {
        guard let step = try? plan(partition: partition, fs: fs) else { return (false, DiskSafety.Refusal.invalidName(partition).localizedDescription) }
        if requireUSB, let whole = SafeEject.wholeDisk(of: partition), !DiskSafety.isExternalUSB(whole) { return (false, DiskSafety.Refusal.notExternal(partition).localizedDescription) }
        var tool = step.tool
        if !tool.hasPrefix("/") { guard let t = MountEngine.tool(tool) else { return (false, "Tool \(tool) not found.") }; tool = t }
        _ = MountEngine.run("/usr/sbin/diskutil", ["unmount", partition])
        let r = MountEngine.run(tool, step.args)
        return (r.status == 0, "$ \(step.description)\n" + r.output)
    }
}
