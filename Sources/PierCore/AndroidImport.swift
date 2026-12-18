import Foundation

public struct ImportSummary: Sendable { public var imported: Int; public var skipped: Int; public var duplicates: Int; public var failed: [String] }

/// Photo import and folder backup from an Android phone over ADB, with a manifest so the same file is never copied twice
/// (by name+size+date) and identical content under another name is detected (SHA-256) and dropped.
public enum AndroidImport {
    struct Manifest: Codable { var seen: [String: String] = [:]   // "name|size|modified" -> sha256
                                var hashes: [String: String] = [:] }   // sha256 -> first local file name

    public static func run(_ d: AndroidDevice, remote: String = "/sdcard/DCIM/Camera", local: String, limit: Int = .max, progress: ((String) -> Void)? = nil) -> ImportSummary {
        let fm = FileManager.default; try? fm.createDirectory(atPath: local, withIntermediateDirectories: true)
        let mpath = local + "/.pier-import.json"
        var m = (try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: mpath)))) ?? Manifest()
        var imported = 0, skipped = 0, dups = 0; var failed: [String] = []
        for e in AndroidADB.list(d, path: remote) where !e.isDirectory {
            if imported >= limit { break }
            let key = "\(e.name)|\(e.size)|\(e.modified)"
            if m.seen[key] != nil { skipped += 1; continue }
            let dst = local + "/" + e.name
            progress?(e.name)
            if let err = AndroidADB.pull(d, remote: e.path, to: dst) { failed.append("\(e.name): \(err)"); continue }
            guard let h = Hashing.sha256(file: dst) else { failed.append(e.name); continue }
            m.seen[key] = h
            if m.hashes[h] != nil { try? fm.removeItem(atPath: dst); dups += 1 } else { m.hashes[h] = e.name; imported += 1 }
        }
        if let data = try? JSONEncoder().encode(m) { try? data.write(to: URL(fileURLWithPath: mpath)) }
        return ImportSummary(imported: imported, skipped: skipped, duplicates: dups, failed: failed)
    }
}

extension AndroidADB {
    /// Wireless debugging: `pair HOST:PORT CODE` (the six-digit code shown on the phone, valid for minutes), then `connect HOST:PORT`.
    public static func pair(hostPort: String, code: String) -> String { run(["pair", hostPort, code]).output.trimmingCharacters(in: .whitespacesAndNewlines) }
    public static func connect(hostPort: String) -> String { run(["connect", hostPort]).output.trimmingCharacters(in: .whitespacesAndNewlines) }
}
