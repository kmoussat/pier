import Foundation

public struct ExtractedFile: Sendable { public var path: String; public var data: Data }

public struct CopyOutResult: Sendable { public var written: [String]; public var skipped: [String]; public var bytes: Int64 }

/// Copy-out from the mini-VM: the guest prints the requested files framed as `FILE <size> <base64 path>`, base64 content, `END`.
/// The host decodes and writes them itself. The guest is untrusted, so only regular files are accepted, names are sanitised
/// (no absolute paths, no `..`), nothing is executed or given a permission bit, existing files are never overwritten, and every file
/// gets the macOS quarantine flag so Gatekeeper treats it as a download.
public enum VMExtract {
    public static let maxTotalBytes: Int64 = 256 << 20

    public static func parse(_ text: String) -> [ExtractedFile] {
        var out: [ExtractedFile] = []
        var current: (path: String, size: Int, body: String)?
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line.hasPrefix("FILE "), current == nil {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3, let size = Int(parts[1]), let pd = Data(base64Encoded: parts[2]), let path = String(data: pd, encoding: .utf8) else { continue }
                current = (path, size, "")
            } else if line == "END", let c = current {
                if let d = Data(base64Encoded: c.body, options: .ignoreUnknownCharacters), d.count == c.size { out.append(ExtractedFile(path: c.path, data: d)) }
                current = nil
            } else if current != nil { current!.body += line }
        }
        return out
    }

    /// A relative path that stays inside the destination, or nil.
    public static func safeRelativePath(_ p: String) -> String? {
        if p.isEmpty || p.hasPrefix("/") || p.contains("\0") { return nil }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return nil }
        return parts.joined(separator: "/")
    }

    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension, dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let n = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            let u = dir.appendingPathComponent(n); if !fm.fileExists(atPath: u.path) { return u }; i += 1
        }
    }

    public static func write(_ files: [ExtractedFile], to folder: URL, keepFolders: Bool = true) -> CopyOutResult {
        var written: [String] = [], skipped: [String] = []; var bytes: Int64 = 0
        let fm = FileManager.default
        let stamp = String(Int(Date().timeIntervalSince1970), radix: 16)
        for f in files {
            guard let rel = safeRelativePath(f.path) else { skipped.append(f.path + " (unsafe name)"); continue }
            let target = keepFolders ? folder.appendingPathComponent(rel) : folder.appendingPathComponent((rel as NSString).lastPathComponent)
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let dest = uniqueURL(target)
                guard fm.createFile(atPath: dest.path, contents: f.data, attributes: [.posixPermissions: 0o644]) else { skipped.append(f.path + " (could not write)"); continue }
                let q = "0081;\(stamp);Pier;"
                _ = q.withCString { setxattr(dest.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }
                written.append(dest.path); bytes += Int64(f.data.count)
            } catch { skipped.append(f.path + " (\(error.localizedDescription))") }
        }
        return CopyOutResult(written: written, skipped: skipped, bytes: bytes)
    }
}

extension VMRead {
    /// Copies the given files (paths as listed by the scan) out of a drive image through the embedded VM into `destination`.
    public static func copyOut(image: String, paths: [String], destination: URL, expectedBytes: Int64 = 0) -> Result<CopyOutResult, Failure> {
        guard let e = embedded() else { return .failure(.guest("Copy-out needs the embedded mini-VM (Docker is not supported for it).")) }
        if expectedBytes > VMExtract.maxTotalBytes { return .failure(.guest("The selection is \(ByteCountFormatter.string(fromByteCount: expectedBytes, countStyle: .file)); copy-out is limited to \(ByteCountFormatter.string(fromByteCount: VMExtract.maxTotalBytes, countStyle: .file)) at a time. Select fewer files.")) }
        let clean = paths.filter { VMExtract.safeRelativePath($0) != nil && !$0.contains("\n") }
        guard !clean.isEmpty else { return .failure(.guest("Nothing to copy.")) }
        let req = NSTemporaryDirectory() + "pier-request-\(getpid())-\(Int(Date().timeIntervalSince1970)).txt"
        FileManager.default.createFile(atPath: req, contents: Data((clean.joined(separator: "\n") + "\n").utf8))
        defer { try? FileManager.default.removeItem(atPath: req) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: e.tool)
        p.arguments = [e.kernel, e.initrd, image, "--request", req, "--timeout", "900"]
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return .failure(.guest(error.localizedDescription)) }
        let data = out.fileHandleForReading.readDataToEndOfFile(); _ = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { return .failure(.guest("The mini-VM could not extract the files.")) }
        let files = VMExtract.parse(String(decoding: data, as: UTF8.self))
        let total = files.reduce(Int64(0)) { $0 + Int64($1.data.count) }
        if total > VMExtract.maxTotalBytes { return .failure(.guest("The guest returned more data than allowed.")) }
        var r = VMExtract.write(files, to: destination)
        for p in paths where !clean.contains(p) { r.skipped.append(p + " (unsafe name)") }
        for p in clean where !files.contains(where: { $0.path == p }) { r.skipped.append(p + " (not found or not a regular file)") }
        return .success(r)
    }
}
