import Foundation

public struct VMEntry: Sendable, Hashable, Identifiable {
    public var id: String { path }
    public var path: String          // relative to the drive root, "/" separated
    public var size: Int64
    public enum Flag: String, Sendable { case malware = "malware", autorun = "autorun", disguised = "disguised name", program = "program", script = "script", archive = "archive" }
    public var flags: [Flag]
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { let f = (path as NSString).deletingLastPathComponent; return f }

    /// Flags from the name (and the malware hit list). The guest's content-based checks only produce counts, so a renamed program is not flagged here.
    public static func flags(for path: String, malwarePaths: Set<String>) -> [Flag] {
        let n = (path as NSString).lastPathComponent.lowercased()
        let ext = (n as NSString).pathExtension
        var f: [Flag] = []
        if malwarePaths.contains(path) { f.append(.malware) }
        if n == "autorun.inf" { f.append(.autorun) }
        let parts = n.split(separator: ".")
        let docExt: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "jpg", "jpeg", "png", "txt", "mp3", "mp4", "zip"]
        let runExt: Set<String> = ["exe", "scr", "com", "bat", "cmd", "js", "vbs", "ps1", "msi", "lnk", "jar"]
        if parts.count >= 3, docExt.contains(String(parts[parts.count - 2])), runExt.contains(ext) { f.append(.disguised) }
        if ["exe", "dll", "scr", "msi", "com", "app", "pkg", "dmg", "jar", "so", "dylib"].contains(ext) { f.append(.program) }
        if ["sh", "bat", "cmd", "ps1", "vbs", "js", "command", "py", "pl"].contains(ext) { f.append(.script) }
        if ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz", "iso"].contains(ext) { f.append(.archive) }
        return f
    }
}

public struct VMReadReport: Sendable {
    public var entries: [VMEntry] = []
    public var imagePath: String?     // set when the temporary image was kept for copy-out; the caller must delete it
    public var truncated = false
    public var sha256: String, filesystem: String
    public var bytes: Int64, files: Int
    public var autorun: Int, doubleExtension: Int, executables: Int, scripts: Int, archives: Int, malware: Int
    public var malwareNames: [String]
    public var officialSignatures: Bool
    public var engine: String = "Docker"
    public var verdict: String {
        if malware > 0 { return "Malware signatures matched: do not open these files." }
        if autorun + doubleExtension > 0 { return "Suspicious items found (autorun or disguised file names): be careful." }
        if executables + scripts > 0 { return "No known malware, but the drive contains programs or scripts." }
        return "Nothing suspicious found."
    }
    public var text: String {
        """
        Read through the mini-VM (\(engine); no network, nothing mounted on this Mac)
        Filesystem: \(filesystem)   Files: \(files)   Size: \(bytes) bytes
        SHA-256 of the image: \(sha256)
        Autorun files: \(autorun)   Disguised names (e.g. .pdf.exe): \(doubleExtension)
        Programs: \(executables)   Scripts: \(scripts)   Archives: \(archives)
        Malware matches: \(malware)\(malwareNames.isEmpty ? "" : "\n  " + malwareNames.joined(separator: "\n  "))
        Signatures: \(officialSignatures ? "official ClamAV database" : "Pier test signature only (run the signature update for full coverage)")
        Verdict: \(verdict)
        """
    }
}

/// "Read USB through a mini-VM": the drive is copied read-only (by the privileged helper, which refuses internal disks and policy-blocked
/// devices) into a temporary image, and only that image is streamed into a locked-down Linux guest (Docker: no network, read-only root,
/// no capabilities, no shared folders). 7-Zip parses the filesystem in user space, so neither macOS nor the guest kernel mounts untrusted
/// filesystem structures. This is an inspection route, not a way around device control: a blocked device is never attached or read.
public enum VMRead {
    public enum Failure: Error, LocalizedError, Sendable {
        case noDocker, noScript, imaging(String), guest(String)
        public var errorDescription: String? {
            switch self {
            case .noDocker: "The mini-VM is not available: this build has no embedded Linux guest and Docker Desktop was not found."
            case .noScript: "The quarantine scanner is missing from this Pier build."
            case .imaging(let m): m
            case .guest(let m): "The mini-VM scan failed: \(m)"
            }
        }
    }

    public static func dockerPath() -> String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The embedded Linux guest (Apple Virtualization framework): tool, kernel, initramfs and optional signature disk. No Docker needed.
    public struct Embedded: Sendable { public var tool: String, kernel: String, initrd: String, db: String? }
    public static func embedded() -> Embedded? {
        let fm = FileManager.default
        let support = NSHomeDirectory() + "/Library/Application Support/Pier/VM"
        var roots: [(tool: String, assets: String)] = []
        if let r = Bundle.main.resourcePath { roots.append((r + "/../Helpers/pier-vm", r + "/VM")) }
        let cwd = fm.currentDirectoryPath
        roots.append((cwd + "/.build/debug/pier-vm", cwd + "/ThirdParty/vm")); roots.append((cwd + "/.build/release/pier-vm", cwd + "/ThirdParty/vm"))
        for r in roots where fm.isExecutableFile(atPath: r.tool) && fm.fileExists(atPath: r.assets + "/Image") && fm.fileExists(atPath: r.assets + "/initramfs") {
            let dbCandidates = [support + "/clamdb.img", r.assets + "/clamdb.img"]
            return Embedded(tool: r.tool, kernel: r.assets + "/Image", initrd: r.assets + "/initramfs", db: dbCandidates.first { fm.fileExists(atPath: $0) })
        }
        return nil
    }

    static func scanEmbedded(_ e: Embedded, image: String) -> Result<VMReadReport, Failure> {
        let p = Process(); p.executableURL = URL(fileURLWithPath: e.tool)
        p.arguments = [e.kernel, e.initrd, image] + (e.db.map { [$0] } ?? []) + ["--timeout", "900"]
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return .failure(.guest(error.localizedDescription)) }
        let data = out.fileHandleForReading.readDataToEndOfFile(); let e2 = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.guest(String(decoding: e2, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? "no report"))
        }
        var r = parse(o); r.engine = "embedded Linux VM"; return .success(r)
    }

    public static func scannerScript() -> String? {
        let fm = FileManager.default
        var candidates = [Bundle.main.resourcePath.map { $0 + "/Scripts/quarantine-scan.sh" }].compactMap { $0 }
        candidates.append(FileManager.default.currentDirectoryPath + "/Scripts/quarantine-scan.sh")
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Scans an existing image (also used by the tests and the command line).
    public static func scan(image: String) -> Result<VMReadReport, Failure> {
        if let e = embedded() { let r = scanEmbedded(e, image: image); if case .success = r { return r } }   // fall back to Docker if the embedded VM fails
        guard let docker = dockerPath() else { return .failure(.noDocker) }
        guard let script = scannerScript() else { return .failure(.noScript) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [script, image]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (docker as NSString).deletingLastPathComponent + ":/usr/bin:/bin:/usr/sbin:/sbin"; p.environment = env
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return .failure(.guest(error.localizedDescription)) }
        let data = out.fileHandleForReading.readDataToEndOfFile(); let e = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.guest(String(decoding: e, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? "no report"))
        }
        return .success(parse(o))
    }

    static func parse(_ o: [String: Any]) -> VMReadReport {
        let f = o["findings"] as? [String: Any] ?? [:]
        func n(_ k: String) -> Int { (f[k] as? Int) ?? 0 }
        let malwareList = o["malware"] as? [String] ?? []
        let malwarePaths = Set(malwareList.compactMap { $0.components(separatedBy: " => ").first })
        let entries = (o["entries"] as? [[String: Any]] ?? []).compactMap { e -> VMEntry? in
            guard let p = e["p"] as? String else { return nil }
            let size = (e["s"] as? Int64) ?? Int64(e["s"] as? Int ?? 0)
            return VMEntry(path: p, size: size, flags: VMEntry.flags(for: p, malwarePaths: malwarePaths))
        }
        var rep = VMReadReport(sha256: o["sha256"] as? String ?? "?", filesystem: o["filesystem"] as? String ?? "unknown", bytes: (o["bytes"] as? Int64) ?? Int64(o["bytes"] as? Int ?? 0),
                            files: o["files"] as? Int ?? 0, autorun: n("autorunInf"), doubleExtension: n("doubleExtension"), executables: n("executables"), scripts: n("scripts"),
                            archives: n("archives"), malware: n("malwareSignatures"), malwareNames: malwareList, officialSignatures: o["officialSignatures"] as? Bool ?? false)
        rep.entries = entries; rep.truncated = o["truncated"] as? Bool ?? false
        return rep
    }

    /// Temporary image location inside the user's cache folder (the helper only writes new files under /Users/).
    public static func temporaryImagePath(name: String) -> String {
        let dir = NSHomeDirectory() + "/Library/Caches/Pier/vmread"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return dir + "/\(safe.isEmpty ? "device" : safe)-\(Int(Date().timeIntervalSince1970)).img"
    }

    /// Removes temporary drive images left behind (for example after a crash while a copy-out sheet was open).
    public static func cleanOldImages(olderThan seconds: TimeInterval = 3600) {
        let dir = NSHomeDirectory() + "/Library/Caches/Pier/vmread"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for n in names where n.hasSuffix(".img") {
            let p = dir + "/" + n
            if let d = (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date, Date().timeIntervalSince(d) > seconds { try? FileManager.default.removeItem(atPath: p) }
        }
    }

    /// Full flow for a connected drive: read-only image through the helper, scan in the mini-VM, delete the image.
    public static func read(wholeDisk: String, deviceName: String, keepImage: Bool = false) async -> Result<VMReadReport, Failure> {
        if dockerPath() == nil && embedded() == nil { return .failure(.noDocker) }
        let img = temporaryImagePath(name: deviceName)
        var keep = false
        defer { if !(keepImage && keep) { try? FileManager.default.removeItem(atPath: img) } }
        let r = await HelperClient.shared.rescue(source: wholeDisk, destination: img)
        if let e = r.error { return .failure(.imaging(e)) }
        let result = await Task.detached { scan(image: img) }.value
        if keepImage, case .success(var rep) = result { rep.imagePath = img; keep = true; return .success(rep) }
        return result
    }
}
