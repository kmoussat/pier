import Foundation

public enum FSKind: String, Codable, Sendable, CaseIterable { case ntfs, ext }

public struct MountRequest: Sendable {
    public var source: String       // "disk4s1" (BSD name, needs root) or a path to a disk image (user level)
    public var fs: FSKind
    public var mountPoint: String
    public var readOnly: Bool
    public var volumeName: String
    public init(source: String, fs: FSKind, mountPoint: String, readOnly: Bool = false, volumeName: String = "Pier") {
        self.source = source; self.fs = fs; self.mountPoint = mountPoint; self.readOnly = readOnly; self.volumeName = volumeName
    }
}

public struct MountResult: Sendable { public var mountPoint: String; public var readOnly: Bool; public var notes: [String] }

public enum MountError: Error, LocalizedError, Sendable {
    case blockedByPolicy(String), engineMissing(String), fuseMissing, failed(String)
    public var errorDescription: String? {
        switch self {
        case .blockedByPolicy(let s): return "Not mounted: a policy on this Mac blocks \(s). Pier does not work around policies."
        case .engineMissing(let t): return "The tool \(t) was not found. It is bundled with the app; for development set PIER_TOOLS."
        case .fuseMissing: return "FUSE-T is not installed. Install it with: brew install --cask fuse-t"
        case .failed(let s): return s
        }
    }
}

/// Mounts non-native filesystems through FUSE-T using ntfs-3g (NTFS) and fuse2fs (ext2/3/4).
/// Safety rules: never mount a device that policy blocks, never write to a volume that is dirty, hibernated or needs journal recovery.
public enum MountEngine {
    public static func fuseInstalled() -> Bool { FileManager.default.fileExists(atPath: "/usr/local/lib/libfuse-t.dylib") }

    /// Finds a tool: PIER_TOOLS, then the app bundle (Contents/Helpers), then common development locations.
    public static func tool(_ name: String) -> String? {
        var dirs: [String] = []
        if let t = ProcessInfo.processInfo.environment["PIER_TOOLS"] { dirs.append(t) }
        dirs.append(Bundle.main.bundlePath + "/Contents/Helpers")
        dirs.append(URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/opt/homebrew/opt/e2fsprogs/sbin"]
        return dirs.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    public static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    public static func mount(_ req: MountRequest, policy: PolicyEvidence? = nil) throws -> MountResult {
        guard fuseInstalled() else { throw MountError.fuseMissing }
        let bsd = req.source.hasPrefix("/") ? nil : req.source
        if let bsd, let policy, policy.blockedBSDNames.contains(bsd) || policy.definitelyBlocks { throw MountError.blockedByPolicy(bsd) }
        let dev = bsd.map { "/dev/" + $0 } ?? req.source
        var readOnly = req.readOnly
        var notes: [String] = []
        try? FileManager.default.createDirectory(atPath: req.mountPoint, withIntermediateDirectories: true)

        switch req.fs {
        case .ntfs:
            guard let ntfs3g = tool("ntfs-3g") else { throw MountError.engineMissing("ntfs-3g") }
            if !readOnly, let fix = tool("ntfsfix") {
                let r = run(fix, ["-n", dev]).output.lowercased()
                if r.contains("hibernat") || r.contains("fast restart") || r.contains("dirty") || r.contains("unclean") || r.contains("inconsisten") {
                    readOnly = true; notes.append("The volume is dirty or was left hibernated by Windows, so it is mounted read-only. Boot Windows and shut it down fully, or repair it.")
                }
            }
            let opts = (readOnly ? "ro" : "rw") + ",volname=" + req.volumeName
            var out = run(ntfs3g, [dev, req.mountPoint, "-o", opts])
            if out.status != 0, !readOnly, out.output.lowercased().contains("hibernat") || out.output.lowercased().contains("unclean") {
                readOnly = true; notes.append("ntfs-3g refused a writable mount (hibernated or unclean): mounted read-only.")
                out = run(ntfs3g, [dev, req.mountPoint, "-o", "ro,volname=" + req.volumeName])
            }
            if out.status != 0 { throw MountError.failed(out.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        case .ext:
            guard let fuse2fs = tool("fuse2fs") else { throw MountError.engineMissing("fuse2fs") }
            if !readOnly, let fsck = tool("e2fsck") {
                let r = run(fsck, ["-fn", dev])
                if r.status != 0 { readOnly = true; notes.append("The filesystem is not clean (fsck -n reported problems), so it is mounted read-only.") }
            } else if !readOnly { readOnly = true; notes.append("e2fsck is unavailable, so the volume is mounted read-only.") }
            notes.append("fuse2fs does not use the ext4 journal: unmount cleanly before unplugging.")
            let out = run(fuse2fs, [dev, req.mountPoint, "-o", (readOnly ? "ro" : "rw") + ",fakeroot,fsname=" + req.volumeName])
            if out.status != 0 { throw MountError.failed(out.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        // Wait until the mount is visible.
        for _ in 0..<40 {
            if isMounted(req.mountPoint) { return MountResult(mountPoint: req.mountPoint, readOnly: readOnly, notes: notes) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw MountError.failed("The filesystem did not appear at \(req.mountPoint).")
    }

    public static func unmount(_ mountPoint: String) throws {
        let r = run("/sbin/umount", [mountPoint])
        if r.status != 0 { let d = run("/usr/sbin/diskutil", ["unmount", mountPoint]); if d.status != 0 { throw MountError.failed(r.output + d.output) } }
    }

    static func isMounted(_ path: String) -> Bool {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var ptr: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&ptr, MNT_NOWAIT)
        guard let p = ptr, n > 0 else { return false }
        for i in 0..<Int(n) {
            var fs = p[i]
            let on = withUnsafePointer(to: &fs.f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            if on == resolved || on == path { return true }
        }
        return false
    }
}

public enum FSDetect {
    /// Guesses the filesystem of a partition from DiskArbitration/diskutil metadata (no raw reads, no root).
    public static func kind(of bsd: String) -> FSKind? {
        let r = MountEngine.run("/usr/sbin/diskutil", ["info", "-plist", bsd])
        guard let d = (try? PropertyListSerialization.propertyList(from: Data(r.output.utf8), options: [], format: nil)) as? [String: Any] else { return nil }
        let name = ((d["FilesystemName"] as? String) ?? "").lowercased(), content = ((d["Content"] as? String) ?? "").lowercased(), personality = ((d["FilesystemType"] as? String) ?? "").lowercased()
        if name.contains("ntfs") || content.contains("ntfs") || personality.contains("ntfs") { return .ntfs }
        if content.contains("0fc63daf") || content.contains("linux") || name.contains("ext") { return .ext }
        return nil
    }
}
