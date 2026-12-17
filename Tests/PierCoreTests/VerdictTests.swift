import Testing
@testable import PierCore

private func dev(media: Bool = false, mounted: Bool = false, cls: Int = 8, driver: Bool = true) -> USBStorageDevice {
    USBStorageDevice(name: "Test", vendorName: "V", vendorID: 1, productID: 2, locationID: 3, speed: "480 Mb/s", requestedPowerMA: 200, behindHubs: [],
                     interfaceClass: cls, interfaceProtocol: 0x50,
                     driverClasses: driver ? ["IOUSBMassStorageDriver", "IOSCSILogicalUnitNub", "IOBlockStorageDriver"] : [],
                     bsdNames: media ? ["disk9", "disk9s1"] : [], mountPoints: mounted ? ["/Volumes/T"] : [])
}
private let none = PolicyEvidence(managedByMDM: false, items: [])
private func policy(_ e: PolicyEffect, verified: Bool) -> PolicyEvidence { PolicyEvidence(managedByMDM: true, items: [PolicyItem(source: "t", finding: "f", effect: e, verified: verified)]) }
private func healthy() -> DeepProbeResult { DeepProbeResult(attempted: true, errorCode: 0, errorText: "", ready: true, inquiry: "X", capacityBytes: 16_000_000_000, blockSize: 512, senseKey: 0, asc: 0, ascq: 0, mbrSignatureOK: true, firstPartitionType: 12, gptPresent: false, writeProtected: false) }

@Suite struct VerdictTests {
    @Test func mounted() { #expect(Diagnoser.verdict(dev(media: true, mounted: true), none, nil).code == .mountedOK) }
    @Test func notStorage() { #expect(Diagnoser.verdict(dev(cls: 6), none, nil).code == .notStorageClass) }
    @Test func noDriver() { #expect(Diagnoser.verdict(dev(driver: false), none, nil).code == .driverNotAttached) }
    @Test func verifiedPolicy() { #expect(Diagnoser.verdict(dev(), policy(.blocksStorage, verified: true), nil).code == .blockedByPolicy) }
    @Test func noDiskThenHealthy() {
        #expect(Diagnoser.verdict(dev(), none, nil).code == .noDiskCreated)
        #expect(Diagnoser.verdict(dev(), none, healthy()).code == .noDiskCreatedDeviceHealthy)
    }
    @Test func healthyWithSecuritySoftware() { #expect(Diagnoser.verdict(dev(), policy(.mayBlockStorage, verified: false), healthy()).code == .likelyBlockedByPolicy) }
    @Test func faulty() { var d = healthy(); d.senseKey = 3; #expect(Diagnoser.verdict(dev(), none, d).code == .deviceFaulty) }
    @Test func diskNotMounted() { #expect(Diagnoser.verdict(dev(media: true), none, nil).code == .diskNotMounted) }
}

@Suite struct BlockEventTests {
    @Test func loggedBlockOnThisDisk() {
        let p = PolicyEvidence(managedByMDM: true, items: [], blockedBSDNames: ["disk9s1"], recentBlockEvents: 2)
        #expect(Diagnoser.verdict(dev(media: true), p, nil) .code == .blockedByPolicy)
    }
    @Test func blockEventsElsewhereAndNoDisk() {
        let p = PolicyEvidence(managedByMDM: true, items: [], blockedBSDNames: ["disk4s1"], recentBlockEvents: 3)
        #expect(Diagnoser.verdict(dev(), p, nil).code == .likelyBlockedByPolicy)
    }
}
