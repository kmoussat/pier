import Foundation

/// A one-page, shareable diagnosis for an IT or security team. No serial numbers, no file names, no user names.
public enum ITReport {
    public static func markdown(_ dx: Diagnosis, appVersion: String = "dev", generated: Date = Date()) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        var s = "# USB device report (Pier \(appVersion))\n\nGenerated: \(f.string(from: generated))\n\n"
        s += "## Device\n- Name: \(dx.device.vendorName) \(dx.device.name)\n- USB IDs: \(String(format: "%04x:%04x", dx.device.vendorID, dx.device.productID))\n- Speed: \(dx.device.speed), transport: \(dx.device.transportName)\n- Behind hubs/adapters: \(dx.device.behindHubs.isEmpty ? "no" : dx.device.behindHubs.joined(separator: " > "))\n\n"
        s += "## Result\n**\(dx.verdict.headline)** (confidence: \(dx.verdict.confidence.rawValue))\n\n\(dx.verdict.explanation)\n\n"
        s += "## Checks\n"
        for l in dx.layers { s += "- [\(l.status.rawValue)] \(l.title): \(l.detail)\n" }
        if !dx.policy.items.isEmpty {
            s += "\n## Policy evidence\n"
            for i in dx.policy.items { s += "- \(i.verified ? "Read directly" : "Inferred") (\(i.effect.rawValue)): \(i.finding)\n" }
        }
        if let d = dx.deep, d.worked {
            s += "\n## Device self-check (read-only SCSI)\n- Identity: \(d.inquiry)\n- Ready: \(d.ready ? "yes" : "no"), capacity: \(ByteCountFormatter.string(fromByteCount: Int64(d.capacityBytes), countStyle: .decimal)), sense: \(d.senseKey)/\(String(format: "%02x", d.asc))/\(String(format: "%02x", d.ascq))\n"
        }
        if dx.verdict.code == .blockedByPolicy || dx.verdict.code == .likelyBlockedByPolicy {
            s += "\n## Request for an exception (template)\nHello,\n\nMy Mac blocks the USB storage device above (\(dx.device.vendorName) \(dx.device.name), USB ID \(String(format: "%04x:%04x", dx.device.vendorID, dx.device.productID))). The diagnosis above shows the device itself is healthy. I need it for: <reason / project>.\nCould you allow this device, or tell me the approved way to transfer these files?\n\nThank you.\n"
        }
        s += "\n---\nThis report contains no serial numbers, file names or user data. Pier never bypasses security policies.\n"
        return s
    }
}
