import Foundation

public enum FormatTarget: String, Codable, Sendable, CaseIterable { case exfat, fat32, apfs, hfsplus, ntfs, ext4 }
public enum UseCase: String, Codable, Sendable, CaseIterable { case macAndWindows, macOnly, windowsOnly, linuxOnly, cameraOrTV, bootable }

public struct FormatAdvice: Codable, Sendable { public var recommended: FormatTarget; public var reasons: [String]; public var warnings: [String] }

/// "Make it work on Mac and Windows" assistant: picks a filesystem and explains the trade-off in plain words.
public enum FormatAdvisor {
    public static func advise(use: UseCase, largestFileGB: Double = 0, sizeGB: Double = 0) -> FormatAdvice {
        switch use {
        case .macAndWindows:
            var w = ["exFAT has no journal: eject before unplugging, or files can be lost."]
            if sizeGB > 0 && sizeGB < 32 { w.append("For drives under 32 GB FAT32 is also fine, but it cannot store files over 4 GB.") }
            return FormatAdvice(recommended: .exfat, reasons: ["Works for reading and writing on macOS and Windows (and Linux) without extra software.", "No 4 GB file-size limit."], warnings: w)
        case .macOnly:
            return FormatAdvice(recommended: sizeGB > 0 && sizeGB < 0.001 ? .hfsplus : .apfs, reasons: ["Best performance, snapshots and optional encryption on a Mac.", "Use Mac OS Extended (HFS+) instead only for Time Machine on very old Macs."], warnings: ["Windows cannot read APFS."])
        case .windowsOnly:
            return FormatAdvice(recommended: .ntfs, reasons: ["NTFS is Windows' native filesystem (permissions, journal, large files).", "Pier can write to NTFS on a Mac through ntfs-3g."], warnings: ["Without Pier or a driver, a Mac can only read NTFS."])
        case .linuxOnly:
            return FormatAdvice(recommended: .ext4, reasons: ["ext4 is the Linux default (journal, permissions, large files).", "Pier can read and write ext4 on a Mac through fuse2fs."], warnings: ["fuse2fs does not use the journal: always eject cleanly. Windows cannot read ext4."])
        case .cameraOrTV:
            var w = ["Files over 4 GB cannot be stored."]
            if largestFileGB > 4 { w.append("Your largest file is \(String(format: "%.1f", largestFileGB)) GB: this will not fit. Try exFAT if the device supports it.") }
            return FormatAdvice(recommended: .fat32, reasons: ["Almost every camera, TV, car stereo and console reads FAT32."], warnings: w)
        case .bootable:
            return FormatAdvice(recommended: .fat32, reasons: ["UEFI firmware boots from FAT32 partitions."], warnings: ["Use a GPT scheme for UEFI; Pier's wizard does not make installer media yet."])
        }
    }

    /// Description for the confirmation dialog: what will happen, in plain words.
    public static func summary(target: FormatTarget, label: String) -> String {
        "All data on the disk will be erased and replaced by an empty \(name(target)) volume named \"\(label)\". This cannot be undone."
    }
    public static func name(_ t: FormatTarget) -> String { switch t { case .exfat: "exFAT"; case .fat32: "FAT32"; case .apfs: "APFS"; case .hfsplus: "Mac OS Extended (HFS+)"; case .ntfs: "NTFS"; case .ext4: "ext4" } }
}
