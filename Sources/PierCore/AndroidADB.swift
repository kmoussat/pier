import Foundation

public enum ADBState: String, Codable, Sendable { case device, unauthorized, offline, other }

public struct AndroidDevice: Codable, Sendable, Identifiable {
    public var id: String          // adb serial (internal; never shown in diagnostics output)
    public var state: ADBState
    public var model: String
    public var transport: String   // "usb" or "wifi"
    public init(id: String, state: ADBState, model: String, transport: String) { self.id = id; self.state = state; self.model = model; self.transport = transport }
}

public struct AndroidEntry: Codable, Sendable, Identifiable, Hashable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var isDirectory: Bool
    public var size: Int64
    public var modified: String
}

public struct AndroidStorage: Codable, Sendable { public var totalBytes: Int64; public var usedBytes: Int64 }

/// Android access through `adb` (USB debugging). Works without root or the privileged helper and does not fight macOS for the USB interface.
public enum AndroidADB {
    public static func adbPath() -> String? {
        var c: [String] = []
        if let p = ProcessInfo.processInfo.environment["PIER_ADB"] { c.append(p) }
        c.append(Bundle.main.bundlePath + "/Contents/Helpers/adb")
        c += [NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb", "/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
        return c.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    public static func run(_ args: [String], serial: String? = nil) -> (status: Int32, output: String) {
        guard let adb = adbPath() else { return (-1, "adb not found. Install Android platform-tools (brew install --cask android-platform-tools).") }
        return MountEngine.run(adb, (serial.map { ["-s", $0] } ?? []) + args)
    }

    public static func devices() -> [AndroidDevice] {
        let r = run(["devices", "-l"])
        guard r.status == 0 else { return [] }
        var out: [AndroidDevice] = []
        for line in r.output.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2 else { continue }
            let state = ADBState(rawValue: parts[1]) ?? .other
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)).replacingOccurrences(of: "_", with: " ") } ?? "Android device"
            let wifi = parts[0].contains("._adb-tls") || parts[0].contains(":")
            out.append(AndroidDevice(id: parts[0], state: state, model: model, transport: wifi ? "wifi" : "usb"))
        }
        return dedupe(out)
    }

    /// adb lists a phone twice when it is connected by ip:port and also announced by Bonjour (adb-SERIAL._adb-tls-connect). Keep the ip:port entry.
    public static func dedupe(_ list: [AndroidDevice]) -> [AndroidDevice] {
        list.filter { d in
            guard d.id.contains("._adb-tls") else { return true }
            return !list.contains { $0.id != d.id && $0.model == d.model && $0.state == d.state && $0.id.contains(":") && !$0.id.contains("._adb-tls") }
        }
    }

    public static func storage(_ d: AndroidDevice) -> AndroidStorage? {
        let r = run(["shell", "df", "-k", "/sdcard"], serial: d.id)
        guard let last = r.output.split(separator: "\n").last else { return nil }
        let f = last.split(separator: " ", omittingEmptySubsequences: true)
        guard f.count >= 4, let t = Int64(f[1]), let u = Int64(f[2]) else { return nil }
        return AndroidStorage(totalBytes: t * 1024, usedBytes: u * 1024)
    }

    /// Lists ONE folder (never walks a tree).
    public static func list(_ d: AndroidDevice, path: String) -> [AndroidEntry] {
        let safe = shellQuote(path.hasSuffix("/") ? path : path + "/")
        let r = run(["shell", "ls -la \(safe)"], serial: d.id)
        guard r.status == 0 else { return [] }
        var out: [AndroidEntry] = []
        for line in r.output.split(separator: "\n") {
            // drwxrwx--x 4 u0_a123 media_rw 3452 2026-12-01 10:22 Name with spaces
            let cols = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true).map(String.init)
            guard cols.count == 8, cols[0].count >= 10, let first = cols[0].first, "d-l".contains(first) else { continue }
            var name = cols[7]; if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }; if name == "." || name == ".." { continue }
            let base = path.hasSuffix("/") ? path : path + "/"
            out.append(AndroidEntry(name: name, path: base + name, isDirectory: first == "d" || first == "l", size: Int64(cols[4]) ?? 0, modified: cols[5] + " " + cols[6]))
        }
        return out.sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
    }

    public static func pull(_ d: AndroidDevice, remote: String, to local: String) -> String? {
        let r = run(["pull", remote, local], serial: d.id); return r.status == 0 ? nil : r.output
    }
    public static func push(_ d: AndroidDevice, local: String, to remote: String) -> String? {
        let r = run(["push", local, remote], serial: d.id); return r.status == 0 ? nil : r.output
    }
    public static func makeFolder(_ d: AndroidDevice, path: String) -> String? {
        let r = run(["shell", "mkdir -p \(shellQuote(path))"], serial: d.id); return r.status == 0 ? nil : r.output
    }
    public static func delete(_ d: AndroidDevice, path: String) -> String? {
        guard path.hasPrefix("/sdcard/") || path.hasPrefix("/storage/emulated/0/"), !path.contains("..") else { return "Refused: only shared storage can be changed." }
        let r = run(["shell", "rm -r \(shellQuote(path))"], serial: d.id); return r.status == 0 ? nil : r.output
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
