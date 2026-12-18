import Foundation
import CryptoKit

public struct RescueReport: Sendable { public var bytesRead: Int64; public var badRanges: [(offset: Int64, length: Int64)]; public var sha256: String; public var seconds: Double }

/// Read-only imaging of a failing drive (ddrescue-style, simplified): 1 MiB reads; a failed read is retried in 4 KiB steps and unreadable
/// parts are filled with zeros and logged. The source is never written. Needs root for raw devices (the helper runs it); regular files work for tests.
public enum Rescue {
    public static func image(source: String, to dest: String, progress: ((Double) -> Void)? = nil) -> RescueReport? {
        let big = 1 << 20, small = 4096
        let fd = open(source, O_RDONLY); guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat(); fstat(fd, &st)
        var total = Int64(st.st_size)
        if total == 0 { var blocks: UInt64 = 0, bsize: UInt32 = 0; _ = ioctl(fd, 0x40086419, &blocks); _ = ioctl(fd, 0x40046418, &bsize); total = Int64(blocks) * Int64(bsize) }   // DKIOCGETBLOCKCOUNT / DKIOCGETBLOCKSIZE
        FileManager.default.createFile(atPath: dest, contents: nil)
        guard let out = FileHandle(forWritingAtPath: dest) else { return nil }
        defer { try? out.close() }
        var hasher = SHA256(); var bad: [(Int64, Int64)] = []; var off: Int64 = 0; let t0 = Date()
        var buf = [UInt8](repeating: 0, count: big)
        func readAt(_ o: Int64, _ n: Int) -> Int { pread(fd, &buf, n, off_t(o)) }
        while total == 0 || off < total {
            let want = total > 0 ? Int(min(Int64(big), total - off)) : big
            let n = readAt(off, want)
            if n > 0 { let d = Data(buf[0..<n]); try? out.write(contentsOf: d); hasher.update(data: d); off += Int64(n) }
            else if n == 0 { break }
            else {   // error: retry sector-wise
                var step: Int64 = 0
                while step < Int64(want) {
                    let sz = Int(min(Int64(small), Int64(want) - step))
                    let m = readAt(off + step, sz)
                    if m > 0 { let d = Data(buf[0..<m]); try? out.write(contentsOf: d); hasher.update(data: d); step += Int64(m) }
                    else { let z = Data(count: sz); try? out.write(contentsOf: z); hasher.update(data: z); if let last = bad.last, last.0 + last.1 == off + step { bad[bad.count - 1].1 += Int64(sz) } else { bad.append((off + step, Int64(sz))) }; step += Int64(sz) }
                }
                off += Int64(want)
            }
            if total > 0 { progress?(Double(off) / Double(total)) }
        }
        return RescueReport(bytesRead: off, badRanges: bad.map { (offset: $0.0, length: $0.1) }, sha256: hasher.finalize().map { String(format: "%02x", $0) }.joined(), seconds: Date().timeIntervalSince(t0))
    }
}
