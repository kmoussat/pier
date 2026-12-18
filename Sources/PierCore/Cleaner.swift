import Foundation

public struct CleanItem: Sendable { public var path: String; public var bytes: Int64 }

public enum Cleaner {
    /// macOS metadata that confuses other systems: .DS_Store, AppleDouble ._ files, Trashes, fseventsd, Spotlight and Time Machine leftovers.
    static let dirNames: Set<String> = [".Trashes", ".fseventsd", ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100", ".apdisk", ".VolumeIcon.icns"]
    static func isJunk(_ name: String, isDir: Bool) -> Bool {
        if isDir { return dirNames.contains(name) }
        return name == ".DS_Store" || name.hasPrefix("._") || name == ".metadata_never_index" || name == ".com.apple.timemachine.donotpresent"
    }

    /// Plain POSIX directory walk: Foundation's enumerators can hide AppleDouble (._) files, which are exactly what we look for.
    static func entries(_ dir: String) -> [(name: String, isDir: Bool, size: Int64)] {
        guard let d = opendir(dir) else { return [] }
        defer { closedir(d) }
        var out: [(String, Bool, Int64)] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if name == "." || name == ".." { continue }
            var st = stat(); let isDir: Bool; var size: Int64 = 0
            if lstat(dir + "/" + name, &st) == 0 { isDir = (st.st_mode & S_IFMT) == S_IFDIR; size = Int64(st.st_size) } else { isDir = e.pointee.d_type == DT_DIR }
            out.append((name, isDir, size))
        }
        return out
    }

    public static func find(in root: String) -> [CleanItem] {
        var out: [CleanItem] = []
        func walk(_ dir: String) {
            for e in entries(dir) {
                let path = dir + "/" + e.name
                if isJunk(e.name, isDir: e.isDir) { out.append(CleanItem(path: path, bytes: e.isDir ? directorySize(URL(fileURLWithPath: path)) : e.size)) }
                else if e.isDir { walk(path) }
            }
        }
        walk(root)
        return out
    }

    public static func remove(_ items: [CleanItem]) -> (removed: Int, failed: [String]) {
        var n = 0; var failed: [String] = []
        for i in items { do { try FileManager.default.removeItem(atPath: i.path); n += 1 } catch { failed.append(i.path) } }
        return (n, failed)
    }

    static func directorySize(_ url: URL) -> Int64 {
        var t: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) { for case let u as URL in e { t += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) } }
        return t
    }
}

/// Disk usage by top-level folder, and duplicate-file finder (size first, then SHA-256).
public enum DiskAnalysis {
    public static func usage(of root: String, depth: Int = 1) -> [(name: String, bytes: Int64)] {
        let fm = FileManager.default
        guard let kids = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var rows: [(String, Int64)] = []
        for k in kids {
            let p = root + "/" + k; var isDir: ObjCBool = false
            fm.fileExists(atPath: p, isDirectory: &isDir)
            rows.append((k, isDir.boolValue ? Cleaner.directorySize(URL(fileURLWithPath: p)) : Int64((try? fm.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0)))
        }
        return rows.sorted { $0.1 > $1.1 }
    }

    public static func duplicates(in root: String, minBytes: Int64 = 1024) -> [[String]] {
        var bySize: [Int64: [String]] = [:]
        if let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let u as URL in e {
                let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if v?.isRegularFile == true, let s = v?.fileSize, Int64(s) >= minBytes { bySize[Int64(s), default: []].append(u.path) }
            }
        }
        var groups: [[String]] = []
        for (_, paths) in bySize where paths.count > 1 {
            var byHash: [String: [String]] = [:]
            for p in paths { if let h = Hashing.sha256(file: p) { byHash[h, default: []].append(p) } }
            groups += byHash.values.filter { $0.count > 1 }
        }
        return groups.sorted { $0.count > $1.count }
    }
}
