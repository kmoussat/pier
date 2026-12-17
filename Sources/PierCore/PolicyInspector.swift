import Foundation

/// Read-only look at local policies that can stop external storage from appearing or mounting.
/// It never changes anything and never tries to bypass a policy.
public enum PolicyInspector {
    /// Bundle-ID prefixes of endpoint-security products that can enforce USB device control.
    /// Presence only means "may block"; the policy itself is not readable from outside the product.
    static let deviceControlCapable: [(prefix: String, product: String)] = [
        ("com.broadcom.sea", "Symantec/Broadcom Endpoint Security"), ("com.symantec", "Symantec Endpoint Protection"),
        ("com.crowdstrike", "CrowdStrike Falcon"), ("com.microsoft.wdav", "Microsoft Defender for Endpoint"),
        ("com.sentinelone", "SentinelOne"), ("com.jamf.protect", "Jamf Protect"), ("com.eset", "ESET"),
        ("com.sophos", "Sophos"), ("com.trendmicro", "Trend Micro"), ("com.mcafee", "McAfee/Trellix"),
        ("com.trellix", "Trellix"), ("com.paloaltonetworks.cortex", "Cortex XDR"), ("com.forcepoint", "Forcepoint"),
        ("com.digitalguardian", "Digital Guardian"), ("com.netskope", "Netskope"), ("com.zscaler", "Zscaler"),
        ("com.carbonblack", "VMware Carbon Black"), ("com.vmware.carbonblack", "VMware Carbon Black"),
        ("com.cisco.endpoint", "Cisco Secure Endpoint"), ("com.ws1.hub.endpointsecurity", "Workspace ONE endpoint security"),
    ]

    public static func inspect(checkLog: Bool = true, logMinutes: Int = 30) -> PolicyEvidence {
        var items: [PolicyItem] = []
        var blocked: [String] = [], events = 0
        let managed = mdmEnrolled()
        if managed { items.append(PolicyItem(source: "profiles status -type enrollment", finding: "This Mac is enrolled in MDM (device management).", effect: .informational, verified: true)) }
        items += mountControls()
        items += restrictions()
        items += endpointSecurity()
        items += declarativeDiskManagement(managed)
        if checkLog {
            let r = blockEvents(minutes: logMinutes)
            blocked = r.bsd; events = r.count
            if r.count > 0 {
                items.append(PolicyItem(source: "system log (last \(logMinutes) min)", finding: "Security software logged \(r.count) \"device blocked\" events\(r.names.isEmpty ? "" : " (devices: \(r.names.joined(separator: ", ")))"). A policy on this Mac is actively blocking external devices.", effect: .blocksStorage, verified: true))
            }
        }
        return PolicyEvidence(managedByMDM: managed, items: items, blockedBSDNames: blocked, recentBlockEvents: events)
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func mdmEnrolled() -> Bool {
        let t = run("/usr/bin/profiles", ["status", "-type", "enrollment"]).lowercased()
        return t.contains("mdm enrollment: yes")
    }

    private static func managedPlists(_ name: String) -> [(String, [String: Any])] {
        let user = NSUserName()
        return ["/Library/Managed Preferences/\(name).plist", "/Library/Managed Preferences/\(user)/\(name).plist"].compactMap { path in
            guard let d = NSDictionary(contentsOfFile: path) as? [String: Any] else { return nil }
            return (path, d)
        }
    }

    /// com.apple.systemuiserver "mount-controls": per media class, a list of restrictions (deny, read-only, authenticate...). An empty list means no restriction.
    static func mountControls() -> [PolicyItem] {
        var out: [PolicyItem] = []
        for (path, d) in managedPlists("com.apple.systemuiserver") {
            guard let mc = d["mount-controls"] as? [String: Any] else { continue }
            for key in ["harddisk-external", "harddisk-internal", "disk-image"] {
                let v = (mc[key] as? [String]) ?? []
                if !v.isEmpty {
                    let blocking = v.contains { ["deny", "read-only", "authenticate"].contains($0.lowercased()) }
                    out.append(PolicyItem(source: path, finding: "MDM mount control for \(key): \(v.joined(separator: ", ")).", effect: blocking ? .blocksStorage : .informational, verified: true))
                }
            }
            if out.isEmpty { out.append(PolicyItem(source: path, finding: "MDM mount controls are present but empty for external disks (no restriction).", effect: .informational, verified: true)) }
        }
        return out
    }

    /// com.apple.applicationaccess keys that mention storage or USB (names read from the file; values shown).
    static func restrictions() -> [PolicyItem] {
        var out: [PolicyItem] = []
        for (path, d) in managedPlists("com.apple.applicationaccess") {
            for (k, v) in d where ["usb", "externalstorage", "removable", "mount", "accessor"].contains(where: { k.lowercased().contains($0) }) {
                let off = (v as? Bool) == false
                out.append(PolicyItem(source: path, finding: "Restriction \(k) = \(v).", effect: off ? .blocksStorage : .informational, verified: true))
            }
        }
        return out
    }

    static func endpointSecurity() -> [PolicyItem] {
        let text = run("/usr/bin/systemextensionsctl", ["list"])
        var out: [PolicyItem] = []
        var inES = false
        for line in text.split(separator: "\n") {
            let l = String(line)
            if l.hasPrefix("--- ") { inES = l.contains("endpoint_security") || l.contains("network_extension"); continue }
            guard inES, l.contains("activated enabled") else { continue }
            let cols = l.split(separator: "\t").map(String.init)
            guard cols.count >= 4 else { continue }
            let bundle = cols[3].components(separatedBy: " ").first ?? ""
            if let hit = deviceControlCapable.first(where: { bundle.lowercased().hasPrefix($0.prefix) }), !out.contains(where: { $0.finding.hasPrefix(hit.product) }) {
                out.append(PolicyItem(source: "systemextensionsctl list", finding: "\(hit.product) is active. Products like this can enforce USB device control; the policy itself is not readable from here.", effect: .mayBlockStorage, verified: false))
            }
        }
        return out
    }
}

extension PolicyInspector {
    /// macOS 15+ declarative device management can carry a disk-management setting (ExternalStorage: Allowed / ReadOnly / Disallowed).
    /// The declaration store is protected, so the value is not readable here. We only note whether the DDM disk-management subscriber service is active.
    static func declarativeDiskManagement(_ managed: Bool) -> [PolicyItem] {
        guard managed else { return [] }
        let out = run("/bin/ps", ["-axo", "command"])
        guard out.contains("DiskManagementSubscriber") else { return [] }
        return [PolicyItem(source: "process list", finding: "The macOS disk-management policy service (declarative device management) is active. It may carry an external-storage setting, but its value is protected and cannot be read here.", effect: .informational, verified: false)]
    }
}

extension PolicyInspector {
    /// Reads the unified log for "device blocked" messages written by device-control software (category contains "device_control").
    /// Generic on purpose: it matches the wording, not one product. Needs no special rights for the log lines of system processes.
    static func blockEvents(minutes: Int) -> (count: Int, names: [String], bsd: [String]) {
        let pred = "category CONTAINS \"device_control\" AND (eventMessage CONTAINS \"Blocked the device\" OR eventMessage CONTAINS \"device was blocked\")"
        let text = run("/usr/bin/log", ["show", "--last", "\(minutes)m", "--style", "compact", "--info", "--debug", "--predicate", pred])
        var names = Set<String>(), bsd = Set<String>(), seen = Set<String>(), count = 0
        for line in text.split(separator: "\n") {
            let l = String(line)
            guard l.contains("Blocked the device") || l.contains("device was blocked") else { continue }
            let key = String(l.prefix(23)); if seen.insert(key).inserted { count += 1 }
            if let r = l.range(of: "Blocked the device: ") {
                let rest = String(l[r.upperBound...])
                if let paren = rest.range(of: " (Instance: ") {
                    names.insert(String(rest[..<paren.lowerBound]))
                    let inst = rest[paren.upperBound...]
                    if let dash = inst.firstIndex(of: "-") { bsd.insert(String(inst[..<dash])) }
                }
            }
        }
        return (count, names.sorted(), bsd.sorted())
    }
}
