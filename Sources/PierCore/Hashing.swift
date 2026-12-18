import Foundation
import CryptoKit

public enum Hashing {
    public static func sha256(file path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            guard let d = try? h.read(upToCount: 1 << 20), !d.isEmpty else { return false }
            hasher.update(data: d); return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
