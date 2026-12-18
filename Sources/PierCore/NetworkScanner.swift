import Foundation
import Darwin

public enum NetKind: String, Codable, Sendable {
    case androidPhone, applePhone, phoneOrTablet, computer, router, tvOrCast, printer, speaker, iot, unknown
    public var label: String {
        switch self { case .androidPhone: "Android phone or tablet"; case .applePhone: "iPhone or iPad"; case .phoneOrTablet: "Phone or tablet (private address)"; case .computer: "Computer"; case .router: "Router"; case .tvOrCast: "TV or media player"; case .printer: "Printer"; case .speaker: "Speaker"; case .iot: "Smart device"; case .unknown: "Unknown device" }
    }
    public var symbol: String {
        switch self { case .androidPhone, .applePhone, .phoneOrTablet: "smartphone"; case .computer: "laptopcomputer"; case .router: "wifi.router"; case .tvOrCast: "tv"; case .printer: "printer"; case .speaker: "hifispeaker"; case .iot: "sensor"; case .unknown: "questionmark.circle" }
    }
}

public struct NetDevice: Identifiable, Sendable {
    public var id: String { ip }
    public var ip: String
    public var mac: String
    public var vendor: String?
    public var hostname: String?
    public var kind: NetKind
    public var confidence: Confidence
    public var randomizedMAC: Bool
    public var openPorts: [Int]
    public var adbConnectPort: Int?
    public var adbPairingPort: Int?
    public var evidence: [String]
    public var displayName: String { hostname ?? vendor ?? ip }
}

/// Finds devices on the local Wi-Fi/LAN and guesses what they are from: the ADB Bonjour services (certain), host name, MAC vendor (IEEE registry),
/// and a few TCP ports. Modern phones use a private (randomised) MAC per network, so the vendor is often unknown: host name and Bonjour are more reliable.
public enum NetworkScanner {
    // MARK: OUI
    private static let ouiLock = NSLock()
    nonisolated(unsafe) private static var ouiTable: [String: String]?
    public static func vendor(forMAC mac: String) -> String? {
        ouiLock.lock(); defer { ouiLock.unlock() }
        if ouiTable == nil {
            var t: [String: String] = [:]
            if let url = Bundle.module.url(forResource: "oui", withExtension: "tsv"), let s = try? String(contentsOf: url, encoding: .utf8) {
                for line in s.split(separator: "\n") { let p = line.split(separator: "\t", maxSplits: 1); if p.count == 2 { t[String(p[0])] = String(p[1]) } }
            }
            ouiTable = t
        }
        let hex = mac.uppercased().split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined()
        guard hex.count >= 6 else { return nil }
        return ouiTable?[String(hex.prefix(6))]
    }
    /// Locally administered bit set: the address is private/randomised and says nothing about the maker.
    public static func isRandomized(_ mac: String) -> Bool {
        guard let first = mac.split(separator: ":").first, let v = UInt8(first, radix: 16) else { return false }
        return v & 0x02 != 0
    }

    // MARK: Local network
    static func localIPv4() -> (ip: UInt32, mask: UInt32, iface: String)? {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return nil }
        defer { freeifaddrs(ifap) }
        var best: (UInt32, UInt32, String)?
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let f = p.pointee
            guard let a = f.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), let m = f.ifa_netmask else { continue }
            let name = String(cString: f.ifa_name)
            guard name.hasPrefix("en"), (f.ifa_flags & UInt32(IFF_UP)) != 0, (f.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if (ip >> 24 == 10) || (ip >> 20 == 0xAC1) || (ip >> 16 == 0xC0A8) { best = (ip, mask, name); if name == "en0" { break } }
        }
        return best
    }
    static func dotted(_ v: UInt32) -> String { "\(v >> 24).\((v >> 16) & 255).\((v >> 8) & 255).\(v & 255)" }

    static func hosts(ip: UInt32, mask: UInt32) -> [UInt32] {
        var m = mask; if (~m) > 1023 { m = 0xFFFFFF00 }   // never sweep more than ~1000 addresses
        let net = ip & m, bcast = net | ~m
        return (net + 1 ..< bcast).filter { $0 != ip }
    }

    /// Sends one UDP datagram to every host so the kernel resolves their MAC (ARP), then reads the ARP table.
    static func arpSweep(_ list: [UInt32]) -> [String: String] {
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return [:] }
        defer { close(s) }
        var payload: UInt8 = 0
        for h in list {
            var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(9).bigEndian; a.sin_addr = in_addr(s_addr: h.bigEndian)
            _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, &payload, 1, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        Thread.sleep(forTimeInterval: 1.5)
        var map: [String: String] = [:]
        for line in MountEngine.run("/usr/sbin/arp", ["-an"]).output.split(separator: "\n") {
            // ? (192.168.1.20) at 1:2:3:4:5:6 on en0 ifscope [ethernet]
            guard let o = line.firstIndex(of: "("), let c = line.firstIndex(of: ")"), let at = line.range(of: " at ") else { continue }
            let ip = String(line[line.index(after: o)..<c]); let rest = line[at.upperBound...]
            let mac = String(rest.prefix { $0 != " " })
            guard mac != "(incomplete)", mac.contains(":"), !mac.hasPrefix("ff:ff") else { continue }
            let norm = mac.split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":")
            map[ip] = norm
        }
        return map
    }

    static func reverseDNS(_ ip: String) -> String? {
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); inet_pton(AF_INET, ip, &a.sin_addr)
        var host = [CChar](repeating: 0, count: 256)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, 256, nil, 0, NI_NAMEREQD) } }
        guard r == 0 else { return nil }
        let h = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return h.isEmpty || h == ip ? nil : h
    }

    static func tcpOpen(_ ip: String, _ port: Int, timeoutMs: Int32 = 350) -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0); guard s >= 0 else { return false }
        defer { close(s) }
        _ = fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK)
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(port).bigEndian; inet_pton(AF_INET, ip, &a.sin_addr)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if r == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var p = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
        guard poll(&p, 1, timeoutMs) > 0 else { return false }
        var err: Int32 = 0; var len = socklen_t(MemoryLayout<Int32>.size); getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }

    /// ADB wireless services advertised over Bonjour, read through adb itself: (ip, connectPort, pairingPort).
    public static func adbServices() -> [String: (connect: Int?, pairing: Int?)] {
        guard AndroidADB.adbPath() != nil else { return [:] }
        var out: [String: (connect: Int?, pairing: Int?)] = [:]
        for line in AndroidADB.run(["mdns", "services"]).output.split(separator: "\n") {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 3, let last = f.last, let colon = last.lastIndex(of: ":"), let port = Int(last[last.index(after: colon)...]) else { continue }
            let ip = String(last[..<colon]); var e = out[ip] ?? (nil, nil)
            if line.contains("_adb-tls-connect") { e.connect = port } else if line.contains("_adb-tls-pairing") { e.pairing = port }
            out[ip] = e
        }
        return out
    }

    static func defaultGateway() -> String? {
        for l in MountEngine.run("/sbin/route", ["-n", "get", "default"]).output.split(separator: "\n") { let t = l.trimmingCharacters(in: .whitespaces); if t.hasPrefix("gateway:") { return t.dropFirst(8).trimmingCharacters(in: .whitespaces) } }
        return nil
    }

    // MARK: Classification (pure, tested)
    static let androidBrands = ["google", "samsung", "xiaomi", "oneplus", "motorola", "huawei", "honor", "oppo", "vivo", "realme", "nothing technology", "hmd global", "nokia", "zte", "tcl", "sony mobile", "fairphone", "lenovo mobile", "asustek"]
    static let routerBrands = ["tp-link", "netgear", "ubiquiti", "d-link", "zyxel", "avm", "mikrotik", "linksys", "arris", "technicolor", "sagemcom", "eero", "virgin media", "askey", "compal"]

    public static func classify(hostname: String?, vendor: String?, randomized: Bool, ports: [Int], isGateway: Bool, adbConnect: Int?, adbPairing: Int?) -> (NetKind, Confidence, [String]) {
        let h = (hostname ?? "").lowercased(), v = (vendor ?? "").lowercased()
        var ev: [String] = []
        if adbConnect != nil || adbPairing != nil { return (.androidPhone, .high, ["Advertises Android wireless debugging (Bonjour)"]) }
        if ports.contains(5555) { return (.androidPhone, .high, ["ADB port 5555 is open"]) }
        for k in ["pixel", "galaxy", "android", "sm-", "redmi", "poco", "oneplus", "moto", "oppo", "vivo", "huawei", "honor", "realme", "nokia"] where h.contains(k) { return (.androidPhone, .high, ["Host name suggests an Android phone (\(hostname ?? ""))"]) }
        for k in ["iphone", "ipad"] where h.contains(k) { return (.applePhone, .high, ["Host name suggests an Apple phone or tablet"]) }
        if ports.contains(62078) { return (.applePhone, .high, ["iOS service port is open"]) }
        for k in ["macbook", "imac", "mac-", "mac.", "desktop-", "laptop-", "-pc"] where h.contains(k) { return (.computer, .medium, ["Host name suggests a computer"]) }
        if ports.contains(9100) || ports.contains(631) || h.contains("printer") || h.contains("laserjet") || v.contains("brother") || v.contains("canon") || v.contains("epson") { return (.printer, .medium, ["Printer ports or name"]) }
        if ports.contains(8008) || ports.contains(8009) || h.contains("chromecast") || h.contains("tv") || ["roku", "lg electronics", "vizio", "hisense"].contains(where: { v.contains($0) }) { return (.tvOrCast, .medium, ["Cast or TV signature"]) }
        if v.contains("sonos") || h.contains("sonos") || h.contains("homepod") || h.contains("echo") { return (.speaker, .medium, ["Speaker name or vendor"]) }
        if isGateway || routerBrands.contains(where: { v.contains($0) }) && (ports.contains(80) || ports.contains(443)) { return (.router, isGateway ? .high : .medium, [isGateway ? "This is the default gateway" : "Router vendor with a web interface"]) }
        if v.contains("apple") { return (.computer, .low, ["Apple device (phone, tablet or Mac)"]) }
        if androidBrands.contains(where: { v.contains($0) }) && !randomized { return (.androidPhone, .medium, ["MAC vendor \(vendor ?? "") makes Android phones"]) }
        if ["espressif", "tuya", "shelly", "raspberry"].contains(where: { v.contains($0) }) { return (.iot, .medium, ["IoT vendor"]) }
        if randomized && ports.isEmpty { return (.phoneOrTablet, .low, ["Private (randomised) MAC address and no open services: typical of a phone or tablet, but the maker cannot be determined"]) }
        if randomized { ev.append("Private (randomised) MAC address: the maker cannot be determined") }
        return (.unknown, .low, ev)
    }

    // MARK: Scan
    public static func scan(progress: (@Sendable (String) -> Void)? = nil) async -> [NetDevice] {
        guard let net = localIPv4() else { return [] }
        progress?("Looking for devices on \(dotted(net.ip & net.mask))...")
        let list = hosts(ip: net.ip, mask: net.mask)
        let arp: [String: String] = await Task.detached { arpSweep(list) }.value
        progress?("Found \(arp.count) devices. Identifying them...")
        let adb: [String: (connect: Int?, pairing: Int?)] = await Task.detached { adbServices() }.value
        let gateway = await Task.detached { defaultGateway() }.value
        let ports = [5555, 62078, 8008, 8009, 9100, 631, 80, 443, 445, 22]
        return await withTaskGroup(of: NetDevice.self) { g in
            let inScope = Set(list.map { dotted($0) })
            for (ip, mac) in arp where inScope.contains(ip) {
                g.addTask {
                    let name = reverseDNS(ip)
                    let open = ports.filter { tcpOpen(ip, $0) }
                    let vend = vendor(forMAC: mac), rnd = isRandomized(mac)
                    let a = adb[ip]
                    let (k, c, ev) = classify(hostname: name, vendor: vend, randomized: rnd, ports: open, isGateway: ip == gateway, adbConnect: a?.connect, adbPairing: a?.pairing)
                    return NetDevice(ip: ip, mac: mac, vendor: vend, hostname: name, kind: k, confidence: c, randomizedMAC: rnd, openPorts: open, adbConnectPort: a?.connect, adbPairingPort: a?.pairing, evidence: ev)
                }
            }
            var all: [NetDevice] = []; for await d in g { all.append(d) }
            // Android candidates first, then other phones, then by IP
            func rank(_ d: NetDevice) -> Int { d.kind == .androidPhone ? 0 : (d.kind == .phoneOrTablet ? 1 : (d.kind == .applePhone ? 2 : (d.kind == .unknown ? 4 : 3))) }
            return all.sorted { (rank($0), $0.ip.split(separator: ".").last.flatMap { Int($0) } ?? 0) < (rank($1), $1.ip.split(separator: ".").last.flatMap { Int($0) } ?? 0) }
        }
    }
}
