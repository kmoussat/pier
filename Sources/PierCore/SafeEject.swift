import Foundation

/// Safe eject: flush, unmount every volume on the disk (including Pier's FUSE mounts), then eject the whole disk.
public enum SafeEject {
    public struct Result: Sendable { public var ok: Bool; public var message: String }

    /// `wholeDisk` is e.g. "disk4". Pier FUSE mounts are unmounted first; diskutil handles the native ones.
    public static func eject(wholeDisk: String, extraMountPoints: [String] = []) -> Result {
        guard wholeDisk.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil else { return Result(ok: false, message: "Not a whole-disk name: \(wholeDisk)") }
        sync()
        for mp in extraMountPoints + pierMounts(for: wholeDisk) { _ = MountEngine.run("/sbin/umount", [mp]) }
        sync()
        let r = MountEngine.run("/usr/sbin/diskutil", ["eject", wholeDisk])
        let text = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if r.status == 0 { return Result(ok: true, message: "OK to unplug. " + text) }
        return Result(ok: false, message: text.isEmpty ? "Could not eject \(wholeDisk)." : text)
    }

    /// Mount points under /Volumes/Pier-* and ~/Pier that currently exist (FUSE mounts do not show the BSD name, so we list ours).
    static func pierMounts(for wholeDisk: String) -> [String] {
        let out = MountEngine.run("/sbin/mount", []).output
        return out.split(separator: "\n").compactMap { line -> String? in
            guard line.contains("fuse-t") || line.contains("macfuse") else { return nil }
            guard let on = line.range(of: " on "), let paren = line.range(of: " (", range: on.upperBound..<line.endIndex) else { return nil }
            let mp = String(line[on.upperBound..<paren.lowerBound])
            return mp.hasPrefix("/Volumes/Pier-") ? mp : nil
        }
    }

    /// Whole-disk name of a partition BSD name ("disk4s1" -> "disk4").
    public static func wholeDisk(of bsd: String) -> String? {
        guard let r = bsd.range(of: #"^disk[0-9]+"#, options: .regularExpression) else { return nil }
        return String(bsd[r])
    }
}
