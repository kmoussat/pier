import Foundation
import CryptoKit

/// Local-only device memory, audit log and organisation allow list. Nothing leaves the Mac. Serial numbers are never stored: devices are keyed by a salted hash of vendor, product and location-independent identity.
public final class DeviceHistory: @unchecked Sendable {
    public struct Entry: Codable, Sendable { public var key: String; public var name: String; public var firstSeen: Date; public var lastSeen: Date; public var times: Int; public var trusted: Bool }
    public struct Event: Codable, Sendable { public var time: Date; public var kind: String; public var device: String; public var detail: String
        public init(time: Date, kind: String, device: String, detail: String) { self.time = time; self.kind = kind; self.device = device; self.detail = detail } }

    public static let shared = DeviceHistory()
    private let dir: URL
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    public init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Pier", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: dir.appendingPathComponent("devices.json")), let e = try? JSONDecoder().decode([String: Entry].self, from: d) { entries = e }
    }

    public static func key(_ d: USBStorageDevice) -> String {
        let h = SHA256.hash(data: Data("pier|\(d.vendorID)|\(d.productID)|\(d.name)".utf8)); return h.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public enum Familiarity: String, Sendable { case new, seen, trusted }

    /// Records a sighting and returns how familiar the device is (before this sighting).
    @discardableResult public func recordSighting(_ d: USBStorageDevice, now: Date = Date()) -> Familiarity {
        lock.lock(); defer { lock.unlock() }
        let k = Self.key(d)
        if var e = entries[k] {
            let f: Familiarity = e.trusted ? .trusted : .seen
            e.lastSeen = now; e.times += 1; entries[k] = e; save(); return f
        }
        entries[k] = Entry(key: k, name: d.name, firstSeen: now, lastSeen: now, times: 1, trusted: false); save()
        log(Event(time: now, kind: "new-device", device: d.name, detail: String(format: "%04x:%04x", d.vendorID, d.productID)))
        return .new
    }

    public func setTrusted(_ d: USBStorageDevice, _ trusted: Bool) { lock.lock(); defer { lock.unlock() }; let k = Self.key(d); if var e = entries[k] { e.trusted = trusted; entries[k] = e; save() } }
    public func all() -> [Entry] { lock.lock(); defer { lock.unlock() }; return entries.values.sorted { $0.lastSeen > $1.lastSeen } }

    public func log(_ e: Event) {
        let f = JSONEncoder(); f.dateEncodingStrategy = .iso8601
        guard var line = try? f.encode(e) else { return }
        line.append(0x0A)
        let url = dir.appendingPathComponent("events.jsonl")
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() } else { try? line.write(to: url) }
    }
    public func events(limit: Int = 200) -> [Event] {
        guard let s = try? String(contentsOfFile: dir.appendingPathComponent("events.jsonl").path, encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return s.split(separator: "\n").suffix(limit).compactMap { try? dec.decode(Event.self, from: Data($0.utf8)) }
    }
    private func save() { if let d = try? JSONEncoder().encode(entries) { try? d.write(to: dir.appendingPathComponent("devices.json")) } }
}

/// Organisation-managed allow list: an MDM can set the managed preference `AllowedUSBIDs` (array of "vvvv:pppp" strings) for io.github.kmoussat.pier.
public enum OrganisationPolicy {
    public static func allowList(defaults: UserDefaults = .standard) -> [String] {
        (defaults.array(forKey: "AllowedUSBIDs") as? [String] ?? []).map { $0.lowercased() }
    }
    public static func isAllowed(_ d: USBStorageDevice, list: [String]) -> Bool? {
        guard !list.isEmpty else { return nil }
        return list.contains(String(format: "%04x:%04x", d.vendorID, d.productID))
    }
}
