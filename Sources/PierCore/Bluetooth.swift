import Foundation
import IOBluetooth
import CoreBluetooth

public enum BTKind: String, Codable, Sendable {
    case phone, headphones, speaker, keyboard, mouse, gamepad, watch, computer, car, tv, printer, health, wearable, unknown
    public var label: String {
        switch self {
        case .phone: "Phone"; case .headphones: "Headphones or headset"; case .speaker: "Speaker"; case .keyboard: "Keyboard"; case .mouse: "Mouse or trackpad"
        case .gamepad: "Game controller"; case .watch: "Watch"; case .computer: "Computer"; case .car: "Car"; case .tv: "TV or media player"; case .printer: "Printer"
        case .health: "Health device"; case .wearable: "Wearable"; case .unknown: "Unknown device"
        }
    }
    public var symbol: String {
        switch self {
        case .phone: "smartphone"; case .headphones: "headphones"; case .speaker: "hifispeaker"; case .keyboard: "keyboard"; case .mouse: "computermouse"
        case .gamepad: "gamecontroller"; case .watch, .wearable: "applewatch"; case .computer: "laptopcomputer"; case .car: "car"; case .tv: "tv"
        case .printer: "printer"; case .health: "heart"; case .unknown: "questionmark.circle"
        }
    }
    /// True for kinds that type or point on your behalf: an unknown one of these is the classic Bluetooth attack surface.
    public var isInputDevice: Bool { self == .keyboard || self == .mouse || self == .gamepad }
}

public struct BTDevice: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var address: String?          // classic devices only; LE addresses rotate and CoreBluetooth hides them
    public var kind: BTKind
    public var confidence: Confidence
    public var paired: Bool
    public var connected: Bool
    public var rssi: Int?
    public var company: String?
    public var lastSeenDaysAgo: Int?
    public var transport: String         // "classic" or "LE"
    public var evidence: [String]
}

/// Pure decoding helpers (unit-tested): Bluetooth Class of Device, SIG company identifiers, GATT appearance values and name hints.
public enum BluetoothClassifier {
    /// Class of Device (24-bit): bits 8-12 major class, bits 2-7 minor class. Source: Bluetooth SIG Assigned Numbers, Baseband.
    public static func kind(classOfDevice cod: UInt32) -> BTKind? {
        guard cod != 0 else { return nil }
        let major = (cod >> 8) & 0x1F, minor = (cod >> 2) & 0x3F
        switch major {
        case 0x01: return .computer
        case 0x02: return .phone
        case 0x04:
            switch minor {
            case 0x01, 0x02, 0x06: return .headphones       // wearable headset, hands-free, headphones
            case 0x05, 0x07, 0x08, 0x09: return .speaker     // loudspeaker, portable, car audio... (0x09 is hi-fi)
            case 0x0A, 0x0B: return .car
            case 0x0C, 0x0D, 0x0E, 0x10, 0x11: return .tv
            default: return .speaker
            }
        case 0x05:
            let sub = (minor >> 4) & 0x3       // bits 6-7 of the minor field: keyboard / pointing device
            if sub == 1 { return .keyboard }
            if sub == 2 { return .mouse }
            if sub == 3 { return .keyboard }
            switch minor & 0xF { case 0x01, 0x02: return .gamepad; default: return .mouse }
        case 0x06: return minor & 0x10 != 0 ? .printer : .unknown
        case 0x07: return .watch
        case 0x09: return .health
        default: return nil
        }
    }

    /// A short table of the companies most often seen on consumer devices. The full list is the SIG "Company Identifiers" file.
    public static let companies: [UInt16: String] = [
        0x004C: "Apple", 0x0075: "Samsung", 0x00E0: "Google", 0x0006: "Microsoft", 0x012D: "Sony", 0x009E: "Bose", 0x0087: "Garmin",
        0x0157: "Anhui Huami (Amazfit)", 0x0171: "Amazon", 0x02D0: "Nothing Technology", 0x038F: "Xiaomi", 0x0046: "Sony Ericsson", 0x000F: "Broadcom",
        0x0059: "Nordic Semiconductor", 0x0002: "Intel", 0x000D: "Texas Instruments", 0x0131: "Cypress", 0x0499: "Ruuvi", 0x0822: "Adafruit",
        0x0310: "Logitech (via Logi)", 0x01D1: "Logitech", 0x0094: "Jabra", 0x0067: "Plantronics", 0x00D2: "Sennheiser", 0x0100: "Harman",
        0x0105: "Fitbit", 0x0A12: "CSR / Qualcomm", 0x000A: "Qualcomm", 0x0D53: "Qualcomm Technologies", 0x01DA: "Logitech", 0x0553: "JBL (Harman)",
    ]

    public static func company(id: UInt16) -> String? { companies[id] }

    /// GATT Appearance (16-bit): category = value >> 6.
    public static func kind(appearance a: UInt16) -> BTKind? {
        // Category = value >> 6: 1 phone, 2 computer, 3 watch, 15 HID (sub 1 keyboard, 2 mouse, 3 joystick, 4 gamepad), 10 media player.
        switch a >> 6 {
        case 1: return .phone; case 2: return .computer; case 3: return .watch; case 10: return .tv
        case 15: switch a & 0x3F { case 1: return .keyboard; case 2: return .mouse; case 3, 4: return .gamepad; default: return .keyboard }
        default: return nil
        }
    }

    public static func kind(fromName n: String) -> BTKind? {
        let s = n.lowercased()
        let table: [(String, BTKind)] = [
            ("airpods", .headphones), ("buds", .headphones), ("headset", .headphones), ("headphone", .headphones), ("wh-1000", .headphones), ("wf-1000", .headphones), ("studio wireless", .headphones), ("beats", .headphones),
            ("speaker", .speaker), ("soundbar", .speaker), ("homepod", .speaker), ("echo", .speaker), ("jbl", .speaker),
            ("keyboard", .keyboard), ("mx keys", .keyboard), ("mouse", .mouse), ("trackpad", .mouse), ("mx master", .mouse),
            ("watch", .watch), ("fitbit", .wearable), ("band", .wearable), ("pixel", .phone), ("iphone", .phone), ("galaxy", .phone), ("redmi", .phone), ("oneplus", .phone),
            ("macbook", .computer), ("imac", .computer), ("tv", .tv), ("chromecast", .tv), ("car", .car), ("printer", .printer), ("controller", .gamepad), ("dualsense", .gamepad), ("joy-con", .gamepad),
        ]
        return table.first(where: { s.contains($0.0) })?.1
    }

    /// What the user should be told about an unknown device that claims to be a keyboard or mouse.
    public static func securityNote(for d: BTDevice) -> String? {
        guard d.kind.isInputDevice else { return nil }
        if d.paired {
            if let days = d.lastSeenDaysAgo, days > 180 { return "Paired input device not seen for \(days) days. If you no longer use it, forget it." }
            return nil
        }
        return "An unpaired device is presenting itself as a \(d.kind.label.lowercased()). Only pair it if you started the pairing yourself."
    }
}

public enum BluetoothScanner {
    /// Bluetooth radio state as macOS reports it, without needing permission (system_profiler reads the controller registry).
    public static func radioState() -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler"); p.arguments = ["SPBluetoothDataType"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "unknown" }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        for l in text.split(separator: "\n") { let t = l.trimmingCharacters(in: .whitespaces); if t.hasPrefix("State:") { return String(t.dropFirst(6)).trimmingCharacters(in: .whitespaces) } }
        return "unknown"
    }

    /// Devices macOS has paired before (classic). Works without a scan.
    public static func paired() -> [BTDevice] {
        var seen = Set<String>()   // macOS can list the same paired phone twice
        let list = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).filter { seen.insert($0.addressString ?? UUID().uuidString).inserted }
        return list.map { d in
            let cod = UInt32(d.classOfDevice)
            let byCod = BluetoothClassifier.kind(classOfDevice: cod)
            let byName = BluetoothClassifier.kind(fromName: d.name ?? "")
            var ev = ["paired with this Mac"]
            if let k = byCod { ev.append("class of device 0x\(String(cod, radix: 16)) says \(k.label.lowercased())") }
            if byCod == nil, let k = byName { ev.append("name suggests \(k.label.lowercased())") }
            let days: Int? = d.getLastInquiryUpdate().map { Int(Date().timeIntervalSince($0) / 86400) }
            return BTDevice(id: d.addressString ?? UUID().uuidString, name: d.name ?? "(no name)", address: d.addressString,
                            kind: byCod ?? byName ?? .unknown, confidence: byCod != nil ? .high : (byName != nil ? .medium : .low),
                            paired: true, connected: d.isConnected(), rssi: nil, company: nil, lastSeenDaysAgo: days, transport: "classic", evidence: ev)
        }
    }
}

/// Live scan: Low Energy advertisements (CoreBluetooth) plus a classic inquiry (IOBluetooth). Both need a running run loop,
/// so call `scan` from the main thread; it spins the loop for `seconds` and returns. Needs the Bluetooth privacy permission.
public final class BluetoothLiveScan: NSObject, CBCentralManagerDelegate, IOBluetoothDeviceInquiryDelegate, @unchecked Sendable {
    private var central: CBCentralManager?
    private var inquiry: IOBluetoothDeviceInquiry?
    private var le: [UUID: BTDevice] = [:]
    private var classic: [String: BTDevice] = [:]
    public private(set) var stateNote = "not started"
    public var log: (String) -> Void = { _ in }

    /// Blocking helper for the command line: spins the main run loop for `seconds`.
    public func scan(seconds: Double) -> [BTDevice] {
        start(classicSeconds: Int(seconds))
        RunLoop.main.run(until: Date().addingTimeInterval(seconds + 1))
        stop()
        return snapshot()
    }

    /// Non-blocking start for the app (delegates run on the main queue; the caller keeps the run loop alive).
    public func start(classicSeconds: Int = 10) {
        central = CBCentralManager(delegate: self, queue: .main)
        inquiry = IOBluetoothDeviceInquiry(delegate: self)
        inquiry?.inquiryLength = UInt8(max(1, min(48, classicSeconds)))
        inquiry?.updateNewDeviceNames = true
        _ = inquiry?.start()
    }

    public func stop() { central?.stopScan(); inquiry?.stop() }

    /// Devices seen so far plus the ones already paired with this Mac, strongest signal first.
    public func snapshot() -> [BTDevice] {
        let pairedNow = BluetoothScanner.paired()
        var out = Array(le.values) + Array(classic.values)
        for p in pairedNow where !out.contains(where: { $0.address == p.address && p.address != nil }) { out.append(p) }
        return out.sorted { ($0.rssi ?? -200) > ($1.rssi ?? -200) }
    }

    // MARK: Low Energy
    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: stateNote = "powered on"; c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        case .unauthorized: stateNote = "Bluetooth permission denied for this app"
        case .poweredOff: stateNote = "Bluetooth is off"
        case .unsupported: stateNote = "Bluetooth LE unsupported"
        default: stateNote = "state \(c.state.rawValue)"
        }
        log("LE: \(stateNote)")
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let advName = ad[CBAdvertisementDataLocalNameKey] as? String
        let name = p.name ?? advName ?? "(no name)"
        var ev: [String] = []
        var kind: BTKind? = nil, conf = Confidence.low, company: String? = nil
        if let m = ad[CBAdvertisementDataManufacturerDataKey] as? Data, m.count >= 2 {
            let id = UInt16(m[m.startIndex]) | (UInt16(m[m.startIndex + 1]) << 8)
            company = BluetoothClassifier.company(id: id) ?? String(format: "company 0x%04X", id)
            ev.append("manufacturer \(company!)")
            // Apple continuity frames: 0x10 nearby info, 0x0C handoff, 0x07 proximity pairing (AirPods), 0x0F nearby action.
            if id == 0x004C, m.count >= 3 { let t = m[m.startIndex + 2]; if t == 0x07 { kind = .headphones; conf = .medium; ev.append("Apple proximity-pairing frame") } }
        }
        if let k = BluetoothClassifier.kind(fromName: name) { kind = kind ?? k; conf = max3(conf, .medium); ev.append("name suggests \(k.label.lowercased())") }
        if let uuids = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            for u in uuids {
                switch u.uuidString.uppercased() {
                case "1812": kind = kind ?? .keyboard; ev.append("advertises HID (keyboard, mouse or gamepad)"); conf = max3(conf, .medium)
                case "180D", "1809", "1810": kind = kind ?? .health; ev.append("advertises a health service")
                case "110B", "110A", "FE2C": ev.append("advertises audio or Fast Pair")
                default: break
                }
            }
        }
        let d = BTDevice(id: p.identifier.uuidString, name: name, address: nil, kind: kind ?? .unknown, confidence: kind == nil ? .low : conf,
                         paired: false, connected: false, rssi: rssi.intValue == 127 ? nil : rssi.intValue, company: company, lastSeenDaysAgo: nil, transport: "LE", evidence: ev)
        // Rotating addresses: keep one row per name+company when a name exists.
        if let key = le.first(where: { $0.value.name == name && name != "(no name)" && $0.value.company == company })?.key { if let r = d.rssi, r > (le[key]?.rssi ?? -200) { le[key]?.rssi = r }; return }
        le[p.identifier] = d
    }
    private func max3(_ a: Confidence, _ b: Confidence) -> Confidence { (a == .high || b == .high) ? .high : ((a == .medium || b == .medium) ? .medium : .low) }

    // MARK: Classic
    public func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        guard let d = device, let addr = d.addressString else { return }
        let cod = UInt32(d.classOfDevice)
        let byCod = BluetoothClassifier.kind(classOfDevice: cod), byName = BluetoothClassifier.kind(fromName: d.name ?? "")
        var ev = ["classic inquiry"]; if let k = byCod { ev.append("class of device says \(k.label.lowercased())") }
        classic[addr] = BTDevice(id: addr, name: d.name ?? "(no name)", address: addr, kind: byCod ?? byName ?? .unknown, confidence: byCod != nil ? .high : (byName != nil ? .medium : .low),
                                 paired: d.isPaired(), connected: d.isConnected(), rssi: Int(d.rawRSSI()) == 127 ? nil : Int(d.rawRSSI()), company: nil, lastSeenDaysAgo: nil, transport: "classic", evidence: ev)
    }
}
