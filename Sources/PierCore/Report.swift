import Foundation

public enum Report {
    public static func text(_ dx: Diagnosis, includeLayers: Bool = true) -> String {
        var s = "\(dx.device.vendorName) \(dx.device.name)  [\(String(format: "%04x:%04x", dx.device.vendorID, dx.device.productID))]\n"
        s += "  \(dx.verdict.headline)  (\(L10n.t("confidence")): \(dx.verdict.confidence.rawValue))\n  \(dx.verdict.explanation)\n"
        for a in dx.verdict.actions { s += "   - \(a)\n" }
        if includeLayers {
            s += "\n  \(L10n.t("report.layers"))\n"
            for l in dx.layers { s += "   \(l.id). [\(l.status.rawValue.uppercased())] \(l.title): \(l.detail)\n" }
        }
        return s
    }
    public static func json(_ all: [Diagnosis]) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? String(decoding: e.encode(all), as: UTF8.self)) ?? "[]"
    }
}
