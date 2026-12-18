import Foundation
import CryptoKit

public struct TransferProgress: Sendable { public var file: String; public var bytesDone: Int64; public var bytesTotal: Int64; public var filesDone: Int; public var filesTotal: Int }
public struct TransferResult: Sendable { public var copied: Int; public var skipped: Int; public var verifiedBytes: Int64; public var failures: [String]; public var seconds: Double }

/// Copies files and folders with resume, SHA-256 verification of every file, and an optional speed limit.
/// Resume: a partial destination file is continued from its current size after its prefix is verified against the source.
public final class TransferEngine: @unchecked Sendable {
    public var verify = true
    public var bytesPerSecondLimit: Int64 = 0   // 0 = unlimited
    public var overwrite = false
    private let cancelLock = NSLock(); private var cancelled = false
    public init() {}
    public func cancel() { cancelLock.lock(); cancelled = true; cancelLock.unlock() }
    private var isCancelled: Bool { cancelLock.lock(); defer { cancelLock.unlock() }; return cancelled }

    public func copy(_ sources: [String], to destDir: String, progress: ((TransferProgress) -> Void)? = nil) -> TransferResult {
        let start = Date(); let fm = FileManager.default
        var files: [(src: String, dst: String, size: Int64)] = []
        for s in sources {
            var isDir: ObjCBool = false; guard fm.fileExists(atPath: s, isDirectory: &isDir) else { continue }
            let base = (s as NSString).lastPathComponent
            if isDir.boolValue, let e = fm.enumerator(atPath: s) {
                try? fm.createDirectory(atPath: destDir + "/" + base, withIntermediateDirectories: true)
                for case let rel as String in e {
                    let p = s + "/" + rel; var d: ObjCBool = false; fm.fileExists(atPath: p, isDirectory: &d)
                    if d.boolValue { try? fm.createDirectory(atPath: destDir + "/" + base + "/" + rel, withIntermediateDirectories: true) }
                    else { files.append((p, destDir + "/" + base + "/" + rel, Int64((try? fm.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0))) }
                }
            } else { files.append((s, destDir + "/" + base, Int64((try? fm.attributesOfItem(atPath: s)[.size] as? Int64) ?? 0))) }
        }
        let total = files.reduce(0) { $0 + $1.size }
        var done: Int64 = 0, copied = 0, skipped = 0, verified: Int64 = 0; var failures: [String] = []
        for (i, f) in files.enumerated() {
            if isCancelled { failures.append("cancelled"); break }
            if !overwrite, let dsize = (try? fm.attributesOfItem(atPath: f.dst)[.size] as? Int64), dsize == f.size, verify, Hashing.sha256(file: f.src) == Hashing.sha256(file: f.dst) { skipped += 1; done += f.size; continue }
            do {
                try copyOne(f.src, f.dst, size: f.size) { chunk in done += chunk; progress?(TransferProgress(file: (f.src as NSString).lastPathComponent, bytesDone: done, bytesTotal: total, filesDone: i, filesTotal: files.count)) }
                if verify {
                    guard Hashing.sha256(file: f.src) == Hashing.sha256(file: f.dst) else { failures.append("checksum mismatch: " + f.src); continue }
                    verified += f.size
                }
                copied += 1
            } catch { failures.append("\(f.src): \(error.localizedDescription)") }
        }
        return TransferResult(copied: copied, skipped: skipped, verifiedBytes: verified, failures: failures, seconds: Date().timeIntervalSince(start))
    }

    private func copyOne(_ src: String, _ dst: String, size: Int64, onChunk: (Int64) -> Void) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard let input = FileHandle(forReadingAtPath: src) else { throw CocoaError(.fileReadNoPermission) }
        defer { try? input.close() }
        var offset: Int64 = 0
        if !overwrite, let existing = (try? fm.attributesOfItem(atPath: dst)[.size] as? Int64), existing > 0, existing < size, prefixMatches(src, dst, length: existing) { offset = existing }
        else { fm.createFile(atPath: dst, contents: nil) }
        guard let output = FileHandle(forWritingAtPath: dst) else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? output.close() }
        try input.seek(toOffset: UInt64(offset)); try output.seek(toOffset: UInt64(offset))
        if offset == 0 { try output.truncate(atOffset: 0) }
        let chunk = 1 << 20; let t0 = Date(); var sent: Int64 = 0
        while true {
            if isCancelled { throw CocoaError(.userCancelled) }
            guard let d = try input.read(upToCount: chunk), !d.isEmpty else { break }
            try output.write(contentsOf: d); sent += Int64(d.count); onChunk(Int64(d.count))
            if bytesPerSecondLimit > 0 { let expected = Double(sent) / Double(bytesPerSecondLimit); let spent = Date().timeIntervalSince(t0); if expected > spent { Thread.sleep(forTimeInterval: expected - spent) } }
        }
        try output.synchronize()
    }

    private func prefixMatches(_ a: String, _ b: String, length: Int64) -> Bool {
        guard let ha = FileHandle(forReadingAtPath: a), let hb = FileHandle(forReadingAtPath: b) else { return false }
        defer { try? ha.close(); try? hb.close() }
        var left = length
        while left > 0 { let n = Int(min(left, 1 << 20)); guard let x = try? ha.read(upToCount: n), let y = try? hb.read(upToCount: n), x == y else { return false }; left -= Int64(n) }
        return true
    }
}
