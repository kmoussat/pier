import Foundation

/// Encrypted vault on any volume: an AES-256 encrypted sparse bundle made with hdiutil (macOS only). The passphrase is passed on stdin, never as an argument.
public enum Vault {
    public enum VaultError: Error, LocalizedError { case failed(String); public var errorDescription: String? { if case .failed(let s) = self { return s }; return nil } }

    private static func run(_ args: [String], passphrase: String) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = args
        let inp = Pipe(), out = Pipe(); p.standardInput = inp; p.standardOutput = out; p.standardError = out
        do { try p.run() } catch { return (-1, "\(error)") }
        inp.fileHandleForWriting.write(Data(passphrase.utf8)); try? inp.fileHandleForWriting.close()
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }

    /// Creates `<folder>/<name>.sparsebundle` (grows on demand up to `sizeGB`).
    @discardableResult public static func create(in folder: String, name: String, sizeGB: Int, passphrase: String, fs: String = "APFS") throws -> String {
        guard !passphrase.isEmpty, sizeGB > 0 else { throw VaultError.failed("A passphrase and a size are required.") }
        let path = folder + "/" + name
        let r = run(["create", "-encryption", "AES-256", "-stdinpass", "-type", "SPARSEBUNDLE", "-fs", fs, "-size", "\(sizeGB)g", "-volname", name, path], passphrase: passphrase)
        guard r.0 == 0 else { throw VaultError.failed(r.1.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return path + ".sparsebundle"
    }

    /// Opens the vault and returns the mount point.
    public static func open(_ bundle: String, passphrase: String) throws -> String {
        let r = run(["attach", "-stdinpass", "-plist", bundle], passphrase: passphrase)
        guard r.0 == 0, let d = r.1.data(using: .utf8), let plist = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) as? [String: Any],
              let ents = plist["system-entities"] as? [[String: Any]], let mp = ents.compactMap({ $0["mount-point"] as? String }).first else { throw VaultError.failed("Could not open the vault (wrong passphrase?).") }
        return mp
    }
    public static func close(_ mountPoint: String) -> Bool { MountEngine.run("/usr/bin/hdiutil", ["detach", mountPoint]).status == 0 }
}
