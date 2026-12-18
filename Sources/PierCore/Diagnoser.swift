import Foundation
import CDeepProbe

public enum Diagnoser {
    public static func diagnose(_ d: USBStorageDevice, policy: PolicyEvidence, deep: DeepProbeResult? = nil) -> Diagnosis {
        var layers: [LayerResult] = []
        func add(_ title: String, _ s: LayerStatus, _ detail: String) { layers.append(LayerResult(id: layers.count + 1, title: title, status: s, detail: detail)) }

        add(L10n.t("layer.bus"), .ok, L10n.f("layer.bus.detail", d.speed, d.requestedPowerMA.map { "\($0) mA" } ?? "?"))
        add(L10n.t("layer.path"), d.behindHubs.isEmpty ? .ok : .warning,
            d.behindHubs.isEmpty ? L10n.t("layer.path.direct") : L10n.f("layer.path.hub", d.behindHubs.joined(separator: " > ")))
        add(L10n.t("layer.descriptors"), d.isMassStorageClass ? .ok : .failed, L10n.f("layer.descriptors.detail", d.transportName))
        add(L10n.t("layer.driver"), d.hasTransportDriver && d.hasSCSILogicalUnit ? .ok : .failed,
            d.hasTransportDriver ? (d.hasSCSILogicalUnit ? L10n.t("layer.driver.ok") : L10n.t("layer.driver.noLUN")) : L10n.t("layer.driver.none"))
        add(L10n.t("layer.media"), d.hasMedia ? .ok : .failed, d.hasMedia ? L10n.f("layer.media.ok", d.bsdNames.joined(separator: ", ")) : L10n.t("layer.media.none"))
        add(L10n.t("layer.mount"), d.isMounted ? .ok : (d.hasMedia ? .warning : .skipped), d.isMounted ? d.mountPoints.joined(separator: ", ") : L10n.t("layer.mount.none"))
        let bw = d.behaviourWarnings
        add(L10n.t("layer.behaviour"), bw.isEmpty ? .ok : .warning, bw.isEmpty ? L10n.t("layer.behaviour.ok") : bw.joined(separator: " "))
        let pStatus: LayerStatus = policy.definitelyBlocks ? .failed : (policy.maybeBlocks ? .warning : .ok)
        add(L10n.t("layer.policy"), pStatus, policy.items.isEmpty ? L10n.t("layer.policy.none") : policy.items.map { $0.finding }.joined(separator: " "))
        if let deep {
            if deep.worked {
                let cap = ByteCountFormatter.string(fromByteCount: Int64(deep.capacityBytes), countStyle: .decimal)
                add(L10n.t("layer.scsi"), deep.healthy ? .ok : .failed, L10n.f("layer.scsi.detail", deep.inquiry, cap, deep.senseKey, deep.asc, deep.ascq))
            } else { add(L10n.t("layer.scsi"), .skipped, deep.errorText) }
        } else { add(L10n.t("layer.scsi"), .skipped, L10n.t("layer.scsi.notrun")) }

        return Diagnosis(device: d, layers: layers, policy: policy, deep: deep, verdict: verdict(d, policy, deep))
    }

    static func verdict(_ d: USBStorageDevice, _ p: PolicyEvidence, _ deep: DeepProbeResult?) -> Verdict {
        func v(_ c: VerdictCode, _ conf: Confidence, _ key: String, _ actions: [String]) -> Verdict {
            Verdict(code: c, confidence: conf, headline: L10n.t("verdict.\(key).headline"), explanation: L10n.t("verdict.\(key).text"), actions: actions.map { L10n.t("action.\($0)") })
        }
        if d.isMounted { return v(.mountedOK, .high, "mountedOK", []) }
        // Security software logged this very disk as blocked: the strongest evidence there is.
        if p.blocks(d) { return v(.blockedByPolicy, .high, "blockedByPolicy", ["askIT", "otherMac"]) }
        if !d.isMassStorageClass { return v(.notStorageClass, .high, "notStorageClass", ["fileTransferMode", "otherCable"]) }
        if !d.hasTransportDriver {
            if p.definitelyBlocks { return v(.blockedByPolicy, .high, "blockedByPolicy", ["askIT", "otherMac"]) }
            return v(.driverNotAttached, .medium, "driverNotAttached", ["allowAccessories", "directPort", "otherMac"])
        }
        if d.hasMedia {
            if p.definitelyBlocks { return v(.blockedByPolicy, .high, "blockedByPolicy", ["askIT", "otherMac"]) }
            return v(.diskNotMounted, .medium, "diskNotMounted", ["diskUtility", "otherMac"])
        }
        // Storage stack exists but macOS never created a disk.
        if p.definitelyBlocks { return v(.blockedByPolicy, .high, "blockedByPolicy", ["askIT", "otherMac"]) }
        // Block events were logged recently for other devices: the disk may have been created and removed again before we looked.
        if p.recentBlockEvents > 0 { return v(.likelyBlockedByPolicy, .medium, "likelyBlockedByPolicy", ["otherMac", "askIT"]) }
        guard let deep, deep.worked else { return v(.noDiskCreated, .low, "noDiskCreated", ["deepCheck", "directPort", "otherMac"]) }
        if !deep.healthy { return v(.deviceFaulty, .medium, "deviceFaulty", ["otherPort", "otherDevice", "backup"]) }
        if p.maybeBlocks { return v(.likelyBlockedByPolicy, .medium, "likelyBlockedByPolicy", ["otherMac", "askIT"]) }
        return v(.noDiskCreatedDeviceHealthy, .medium, "noDiskCreatedDeviceHealthy", ["otherMac", "restart", "directPort"])
    }

    /// Runs the optional deep SCSI probe (read-only). Needs administrator rights; returns a result describing the failure otherwise.
    public static func deepProbe(_ d: USBStorageDevice) -> DeepProbeResult {
        var r = pier_deep_result()
        pier_deep_probe(UInt16(d.vendorID), UInt16(d.productID), &r)
        func s<T>(_ t: T) -> String { withUnsafeBytes(of: t) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) } }
        let inq = [s(r.vendor), s(r.product), s(r.revision)].filter { !$0.isEmpty }.joined(separator: " ")
        return DeepProbeResult(attempted: r.attempted != 0, errorCode: Int(r.error), errorText: s(r.error_text), ready: r.test_unit_ready == 0,
                               inquiry: inq, capacityBytes: r.capacity_bytes, blockSize: Int(r.block_size),
                               senseKey: Int(r.sense_key), asc: Int(r.asc), ascq: Int(r.ascq), mbrSignatureOK: r.mbr_signature_ok != 0,
                               firstPartitionType: Int(r.mbr_partition_type), gptPresent: r.gpt_present != 0,
                               writeProtected: r.write_protected < 0 ? nil : r.write_protected == 1)
    }
}
