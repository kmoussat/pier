import Foundation

public enum LayerStatus: String, Codable, Sendable { case ok, warning, failed, unknown, skipped }

public struct LayerResult: Codable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var status: LayerStatus
    public var detail: String
}

/// One USB mass-storage candidate as seen by the unprivileged scanner.
public struct USBStorageDevice: Codable, Sendable, Identifiable {
    public var id: String { "\(vendorID):\(productID):\(locationID)" }
    public var name: String
    public var vendorName: String
    public var vendorID: Int
    public var productID: Int
    public var locationID: Int
    public var speed: String            // e.g. "480 Mb/s"
    public var requestedPowerMA: Int?
    public var behindHubs: [String]     // names of hubs/docks between the Mac and the device
    public var interfaceClass: Int?     // 8 = mass storage
    public var interfaceProtocol: Int?  // 0x50 bulk-only, 0x62 UAS
    public var driverClasses: [String]  // IOKit classes found under the device (storage stack)
    public var bsdNames: [String]       // whole-disk and partition BSD names (IOMedia)
    public var mountPoints: [String]

    public init(name: String, vendorName: String, vendorID: Int, productID: Int, locationID: Int, speed: String, requestedPowerMA: Int?, behindHubs: [String], interfaceClass: Int?, interfaceProtocol: Int?, driverClasses: [String], bsdNames: [String], mountPoints: [String]) {
        self.name = name; self.vendorName = vendorName; self.vendorID = vendorID; self.productID = productID; self.locationID = locationID; self.speed = speed
        self.requestedPowerMA = requestedPowerMA; self.behindHubs = behindHubs; self.interfaceClass = interfaceClass; self.interfaceProtocol = interfaceProtocol
        self.driverClasses = driverClasses; self.bsdNames = bsdNames; self.mountPoints = mountPoints
    }

    public var isMassStorageClass: Bool { interfaceClass == 8 }
    public var hasTransportDriver: Bool { driverClasses.contains { $0 == "IOUSBMassStorageDriver" || $0 == "IOUSBMassStorageUASDriver" } }
    public var hasSCSILogicalUnit: Bool { driverClasses.contains("IOSCSILogicalUnitNub") }
    public var hasBlockStorage: Bool { driverClasses.contains("IOBlockStorageDriver") }
    public var hasMedia: Bool { !bsdNames.isEmpty }
    public var isMounted: Bool { !mountPoints.isEmpty }
    public var transportName: String {
        switch interfaceProtocol { case 0x50?: return "Bulk-Only"; case 0x62?: return "UAS"; case let p?: return String(format: "protocol 0x%02x", p); default: return "unknown" }
    }
}

public enum PolicyEffect: String, Codable, Sendable { case blocksStorage, mayBlockStorage, informational }

public struct PolicyItem: Codable, Sendable {
    public var source: String       // where it was read (file, command)
    public var finding: String
    public var effect: PolicyEffect
    public var verified: Bool       // true when the finding is read directly from a policy value, false when inferred from the presence of software
    public init(source: String, finding: String, effect: PolicyEffect, verified: Bool) { self.source = source; self.finding = finding; self.effect = effect; self.verified = verified }
}

public struct PolicyEvidence: Codable, Sendable {
    public var managedByMDM: Bool
    public var items: [PolicyItem]
    /// BSD names (e.g. "disk4s1") that security software logged as "blocked", read from the system log.
    public var blockedBSDNames: [String] = []
    /// Number of "device blocked" events found in the recent system log (any device).
    public var recentBlockEvents: Int = 0
    public init(managedByMDM: Bool, items: [PolicyItem], blockedBSDNames: [String] = [], recentBlockEvents: Int = 0) {
        self.managedByMDM = managedByMDM; self.items = items; self.blockedBSDNames = blockedBSDNames; self.recentBlockEvents = recentBlockEvents
    }
    public func blocks(_ d: USBStorageDevice) -> Bool { !Set(blockedBSDNames).isDisjoint(with: d.bsdNames) }
    public var definitelyBlocks: Bool { items.contains { $0.effect == .blocksStorage && $0.verified } }
    public var maybeBlocks: Bool { items.contains { $0.effect == .mayBlockStorage } }
}

public struct DeepProbeResult: Codable, Sendable {
    public var attempted: Bool
    public var errorCode: Int
    public var errorText: String
    public var ready: Bool
    public var inquiry: String
    public var capacityBytes: UInt64
    public var blockSize: Int
    public var senseKey: Int, asc: Int, ascq: Int
    public var mbrSignatureOK: Bool
    public var firstPartitionType: Int
    public var gptPresent: Bool
    public var writeProtected: Bool?
    public init(attempted: Bool, errorCode: Int, errorText: String, ready: Bool, inquiry: String, capacityBytes: UInt64, blockSize: Int, senseKey: Int, asc: Int, ascq: Int, mbrSignatureOK: Bool, firstPartitionType: Int, gptPresent: Bool, writeProtected: Bool?) {
        self.attempted = attempted; self.errorCode = errorCode; self.errorText = errorText; self.ready = ready; self.inquiry = inquiry; self.capacityBytes = capacityBytes; self.blockSize = blockSize
        self.senseKey = senseKey; self.asc = asc; self.ascq = ascq; self.mbrSignatureOK = mbrSignatureOK; self.firstPartitionType = firstPartitionType; self.gptPresent = gptPresent; self.writeProtected = writeProtected
    }
    public var worked: Bool { attempted && errorCode == 0 }
    public var healthy: Bool { worked && ready && capacityBytes > 0 && senseKey == 0 }
}

public enum VerdictCode: String, Codable, Sendable {
    case mountedOK, notStorageClass, driverNotAttached, blockedByPolicy, likelyBlockedByPolicy
    case noDiskCreated, noDiskCreatedDeviceHealthy, deviceFaulty, diskNotMounted, diskNotMountedUnknownFS, unknown
}
public enum Confidence: String, Codable, Sendable { case low, medium, high }

public struct Verdict: Codable, Sendable {
    public var code: VerdictCode
    public var confidence: Confidence
    public var headline: String
    public var explanation: String
    public var actions: [String]
}

public struct Diagnosis: Codable, Sendable, Identifiable {
    public var id: String { device.id }
    public var device: USBStorageDevice
    public var layers: [LayerResult]
    public var policy: PolicyEvidence
    public var deep: DeepProbeResult?
    public var verdict: Verdict
}
