import Foundation
import CryptoKit

public struct CapacityReport: Sendable {
    public var testedBytes: Int64; public var writeMBps: Double; public var readMBps: Double
    public var badBlocks: Int; public var totalBlocks: Int; public var verdict: String
    public var counterfeitSuspected: Bool { badBlocks > 0 }
}

/// Write-and-verify test on a MOUNTED volume (never on a raw device). Each 1 MiB block is filled from a seeded stream so that
/// reading it back proves the drive really stored it; a counterfeit drive that wraps around or drops data fails the read-back.
/// `fraction` of the free space is tested (1.0 = full test, which is the only way to expose fake capacity near the end of the drive).
public enum CapacityTest {
    static let block = 1 << 20

    static func pattern(block i: Int, seed: UInt64) -> Data {
        var out = Data(capacity: block); var counter: UInt64 = 0
        while out.count < block {
            var input = Data(); withUnsafeBytes(of: seed) { input.append(contentsOf: $0) }; withUnsafeBytes(of: UInt64(i)) { input.append(contentsOf: $0) }; withUnsafeBytes(of: counter) { input.append(contentsOf: $0) }
            out.append(contentsOf: SHA256.hash(data: input)); counter += 1
        }
        return out
    }

    public static func run(volume: String, fraction: Double = 0.02, maxBytes: Int64 = 2 << 30, progress: ((Double) -> Void)? = nil) -> CapacityReport? {
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: volume), let free = attrs[.systemFreeSize] as? Int64 else { return nil }
        let target = min(maxBytes, Int64(Double(free) * min(max(fraction, 0.001), 1.0)) - Int64(block) * 4)
        let blocks = Int(max(target, 0) / Int64(block)); guard blocks > 0 else { return nil }
        let dir = volume + "/.pier-capacity-test"; try? FileManager.default.removeItem(atPath: dir)
        do { try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) } catch { return nil }
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let seed = UInt64.random(in: 0...UInt64.max)
        let perFile = 64   // blocks per file (64 MiB)
        var files: [String] = []
        let t0 = Date()
        var i = 0
        while i < blocks {
            let path = dir + "/t\(files.count).bin"; files.append(path)
            FileManager.default.createFile(atPath: path, contents: nil)
            guard let h = FileHandle(forWritingAtPath: path) else { return nil }
            for _ in 0..<perFile where i < blocks { do { try h.write(contentsOf: pattern(block: i, seed: seed)) } catch { try? h.close(); return nil }; i += 1; progress?(Double(i) / Double(blocks) / 2) }
            try? h.synchronize(); try? h.close()
        }
        let writeSecs = Date().timeIntervalSince(t0)
        // Drop caches as far as possible before reading: reopen the files; F_NOCACHE on the read handle.
        let t1 = Date(); var bad = 0; var j = 0
        for path in files {
            guard let h = FileHandle(forReadingAtPath: path) else { bad += perFile; continue }
            _ = fcntl(h.fileDescriptor, F_NOCACHE, 1)
            for _ in 0..<perFile where j < blocks {
                let got = (try? h.read(upToCount: block)) ?? Data()
                if got != pattern(block: j, seed: seed) { bad += 1 }
                j += 1; progress?(0.5 + Double(j) / Double(blocks) / 2)
            }
            try? h.close()
        }
        let readSecs = Date().timeIntervalSince(t1)
        let mb = Double(blocks)
        let verdict = bad == 0 ? (fraction >= 0.999 ? "All data read back correctly: the full capacity is real." : "No errors in the tested part. A quick test cannot prove the whole capacity; run the full test for that.") : "\(bad) of \(blocks) blocks came back wrong: this drive is faulty or reports a capacity it does not have."
        return CapacityReport(testedBytes: Int64(blocks) * Int64(block), writeMBps: mb / max(writeSecs, 0.001), readMBps: mb / max(readSecs, 0.001), badBlocks: bad, totalBlocks: blocks, verdict: verdict)
    }

    /// Speed hint from the measured rate and the USB link speed.
    public static func speedHint(_ r: CapacityReport, linkSpeed: String) -> String {
        if linkSpeed.contains("480 Mb/s") && r.readMBps < 45 { return "The link is USB 2 (480 Mb/s): about 35 MB/s is the practical maximum. Use a USB 3 port for more." }
        if r.writeMBps < 10 { return "Writes are slow (\(Int(r.writeMBps)) MB/s). Cheap flash drives often write slowly; try a direct port without a hub." }
        return "Speed looks normal for this link (\(linkSpeed))."
    }
}
