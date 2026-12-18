import Testing
import Foundation
@testable import PierCore

private func tmp() -> String { let p = NSTemporaryDirectory() + "pier-test-" + UUID().uuidString; try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true); return p }
private func device(classes: [Int] = [8]) -> USBStorageDevice {
    USBStorageDevice(name: "T", vendorName: "V", vendorID: 0x1234, productID: 0xabcd, locationID: 1, speed: "480 Mb/s", requestedPowerMA: 100, behindHubs: [], interfaceClass: 8, interfaceProtocol: 0x50, driverClasses: [], bsdNames: [], mountPoints: [], allInterfaceClasses: classes)
}

@Suite struct AdvisorTests {
    @Test func macAndWindows() { #expect(FormatAdvisor.advise(use: .macAndWindows).recommended == .exfat) }
    @Test func cameraWarnsAboutBigFiles() { let a = FormatAdvisor.advise(use: .cameraOrTV, largestFileGB: 8); #expect(a.recommended == .fat32); #expect(a.warnings.contains { $0.contains("8.0 GB") }) }
    @Test func linuxAndWindowsAndMac() { #expect(FormatAdvisor.advise(use: .linuxOnly).recommended == .ext4); #expect(FormatAdvisor.advise(use: .windowsOnly).recommended == .ntfs); #expect(FormatAdvisor.advise(use: .macOnly).recommended == .apfs) }
}

@Suite struct SafetyTests {
    @Test func diskNames() { #expect(DiskSafety.isWholeDisk("disk4")); #expect(!DiskSafety.isWholeDisk("disk4s1")); #expect(DiskSafety.isPartition("disk12s3")); #expect(!DiskSafety.isWholeDisk("../etc")); #expect(!DiskSafety.isPartition("disk4s1; rm -rf /")) }
    @Test func labelsAreSanitised() { #expect(DiskSafety.cleanLabel("my usb; rm -rf /") == "MYUSBRM-RF"); #expect(DiskSafety.cleanLabel("") == "PIER") }
    @Test func formatPlansRefuseBadNames() { #expect((try? FormatEngine.plan(wholeDisk: "disk4s1", target: .exfat, label: "X")) == nil); #expect((try? FormatEngine.plan(wholeDisk: "/dev/disk0", target: .exfat, label: "X")) == nil) }
    @Test func ntfsPlanHasThreeSteps() throws { let p = try FormatEngine.plan(wholeDisk: "disk5", target: .ntfs, label: "Data"); #expect(p.count == 3); #expect(p.last?.tool == "mkntfs"); #expect(p.last?.args.last == "/dev/disk5s1") }
    @Test func repairPlans() throws { #expect(try RepairEngine.plan(partition: "disk5s1", fs: "ntfs").tool == "ntfsfix"); #expect(try RepairEngine.plan(partition: "disk5s1", fs: "ext4").tool == "e2fsck"); #expect(try RepairEngine.plan(partition: "disk5s1", fs: "exfat").tool == "/usr/sbin/diskutil") }
    @Test func internalDiskIsNotExternalUSB() { #expect(!DiskSafety.isExternalUSB("disk0")); #expect(SafeEject.wholeDisk(of: "disk4s2") == "disk4") }
    @Test func ejectRefusesPartitionName() { #expect(!SafeEject.eject(wholeDisk: "disk4s1").ok) }
}

@Suite struct BehaviourTests {
    @Test func plainStorageIsClean() { #expect(device().behaviourWarnings.isEmpty) }
    @Test func keyboardPlusStorageIsFlagged() { #expect(device(classes: [8, 3]).behaviourWarnings.first?.contains("keyboard") == true) }
    @Test func allowList() { #expect(OrganisationPolicy.isAllowed(device(), list: ["1234:abcd"]) == true); #expect(OrganisationPolicy.isAllowed(device(), list: ["0001:0002"]) == false); #expect(OrganisationPolicy.isAllowed(device(), list: []) == nil) }
}

@Suite struct ReportTests {
    @Test func itReportHasNoSerialOrPaths() {
        let dx = Diagnoser.diagnose(device(), policy: PolicyEvidence(managedByMDM: true, items: [PolicyItem(source: "t", finding: "blocked", effect: .blocksStorage, verified: true)]))
        let md = ITReport.markdown(dx, appVersion: "t")
        #expect(md.contains("1234:abcd")); #expect(md.contains("Request for an exception")); #expect(!md.contains("/Users/"))
    }
}

@Suite struct FileToolTests {
    @Test func cleanerFindsAndRemovesJunk() throws {
        let d = tmp(); defer { try? FileManager.default.removeItem(atPath: d) }
        try "x".write(toFile: d + "/keep.txt", atomically: true, encoding: .utf8); try "x".write(toFile: d + "/.DS_Store", atomically: true, encoding: .utf8)
        try "x".write(toFile: d + "/._keep.txt", atomically: true, encoding: .utf8); try FileManager.default.createDirectory(atPath: d + "/.Trashes/501", withIntermediateDirectories: true)
        let items = Cleaner.find(in: d)
        let names = items.map { ($0.path as NSString).lastPathComponent }.sorted().joined(separator: ",")
        print("CLEANITEMS", names)
        #expect(items.count == 3)
        let r = Cleaner.remove(items); #expect(r.removed == 3); #expect(FileManager.default.fileExists(atPath: d + "/keep.txt"))
    }
    @Test func duplicates() throws {
        let d = tmp(); defer { try? FileManager.default.removeItem(atPath: d) }
        let big = String(repeating: "a", count: 4000)
        try big.write(toFile: d + "/a.txt", atomically: true, encoding: .utf8); try big.write(toFile: d + "/b.txt", atomically: true, encoding: .utf8); try String(repeating: "b", count: 4000).write(toFile: d + "/c.txt", atomically: true, encoding: .utf8)
        let g = DiskAnalysis.duplicates(in: d); #expect(g.count == 1); #expect(g[0].count == 2)
    }
    @Test func transferVerifiesResumesAndSkips() throws {
        let s = tmp(), t = tmp(); defer { try? FileManager.default.removeItem(atPath: s); try? FileManager.default.removeItem(atPath: t) }
        let data = Data((0..<3_000_000).map { UInt8($0 % 251) }); try data.write(to: URL(fileURLWithPath: s + "/f.bin"))
        let e = TransferEngine(); let r = e.copy([s + "/f.bin"], to: t); #expect(r.failures.isEmpty); #expect(r.copied == 1); #expect(r.verifiedBytes == 3_000_000)
        #expect(Hashing.sha256(file: s + "/f.bin") == Hashing.sha256(file: t + "/f.bin"))
        #expect(TransferEngine().copy([s + "/f.bin"], to: t).skipped == 1)   // identical file is skipped
        // resume: truncate the copy to a verified prefix, then copy again
        let h = FileHandle(forWritingAtPath: t + "/f.bin")!; try h.truncate(atOffset: 1_000_000); try h.close()
        let r2 = TransferEngine().copy([s + "/f.bin"], to: t); #expect(r2.copied == 1); #expect(Hashing.sha256(file: s + "/f.bin") == Hashing.sha256(file: t + "/f.bin"))
        // a corrupted partial file (prefix differs) is restarted, not continued
        try Data(repeating: 0xFF, count: 500_000).write(to: URL(fileURLWithPath: t + "/f.bin"))
        #expect(TransferEngine().copy([s + "/f.bin"], to: t).failures.isEmpty); #expect(Hashing.sha256(file: s + "/f.bin") == Hashing.sha256(file: t + "/f.bin"))
    }
    @Test func capacityTestOnHealthyFolder() throws {
        let d = tmp(); defer { try? FileManager.default.removeItem(atPath: d) }
        let r = CapacityTest.run(volume: d, fraction: 0.0001, maxBytes: 8 << 20); #expect(r != nil); #expect(r?.badBlocks == 0); #expect((r?.totalBlocks ?? 0) >= 1)
        #expect(!FileManager.default.fileExists(atPath: d + "/.pier-capacity-test"))
    }
    @Test func rescueCopiesFileAndHashes() throws {
        let d = tmp(); defer { try? FileManager.default.removeItem(atPath: d) }
        let data = Data((0..<2_500_000).map { UInt8($0 % 241) }); try data.write(to: URL(fileURLWithPath: d + "/src.img"))
        let r = Rescue.image(source: d + "/src.img", to: d + "/out.img"); #expect(r?.bytesRead == 2_500_000); #expect(r?.badRanges.isEmpty == true); #expect(r?.sha256 == Hashing.sha256(file: d + "/src.img"))
    }
    @Test func vaultRoundTrip() throws {
        let d = tmp(); defer { try? FileManager.default.removeItem(atPath: d) }
        let b = try Vault.create(in: d, name: "PierVaultTest", sizeGB: 1, passphrase: "correct horse test")
        #expect((try? Vault.open(b, passphrase: "wrong")) == nil)
        let mp = try Vault.open(b, passphrase: "correct horse test"); try "secret".write(toFile: mp + "/a.txt", atomically: true, encoding: .utf8); #expect(Vault.close(mp))
    }
    @Test func historyRemembersAndLogs() {
        let d = URL(fileURLWithPath: tmp()); defer { try? FileManager.default.removeItem(at: d) }
        let h = DeviceHistory(directory: d); #expect(h.recordSighting(device()) == .new); #expect(h.recordSighting(device()) == .seen)
        h.setTrusted(device(), true); #expect(h.recordSighting(device()) == .trusted); #expect(h.events().count == 1)
        #expect(DeviceHistory(directory: d).all().count == 1)   // persisted
    }
}

@Suite struct NetworkTests {
    @Test func randomisedMAC() { #expect(NetworkScanner.isRandomized("da:a1:19:00:11:22")); #expect(!NetworkScanner.isRandomized("3c:5a:b4:00:11:22")) }
    @Test func vendorLookup() { let v = NetworkScanner.vendor(forMAC: "00:1a:11:aa:bb:cc"); #expect(v?.contains("Google") == true) }
    @Test func adbServiceMeansAndroid() { let r = NetworkScanner.classify(hostname: nil, vendor: nil, randomized: true, ports: [], isGateway: false, adbConnect: 41234, adbPairing: nil); #expect(r.0 == .androidPhone); #expect(r.1 == .high) }
    @Test func hostnameHints() {
        #expect(NetworkScanner.classify(hostname: "Pixel-9-Pro.lan", vendor: nil, randomized: true, ports: [], isGateway: false, adbConnect: nil, adbPairing: nil).0 == .androidPhone)
        #expect(NetworkScanner.classify(hostname: "Kens-iPhone.lan", vendor: nil, randomized: true, ports: [], isGateway: false, adbConnect: nil, adbPairing: nil).0 == .applePhone)
        #expect(NetworkScanner.classify(hostname: nil, vendor: "TP-Link Systems", randomized: false, ports: [80], isGateway: true, adbConnect: nil, adbPairing: nil).0 == .router)
        #expect(NetworkScanner.classify(hostname: nil, vendor: nil, randomized: false, ports: [9100], isGateway: false, adbConnect: nil, adbPairing: nil).0 == .printer)
    }
    @Test func randomisedWithoutHintsLooksLikeAPhone() { let r = NetworkScanner.classify(hostname: nil, vendor: nil, randomized: true, ports: [], isGateway: false, adbConnect: nil, adbPairing: nil); #expect(r.0 == .phoneOrTablet); #expect(r.1 == .low); #expect(r.2.first?.contains("randomised") == true) }
    @Test func randomisedWithServicesStaysUnknown() { let r = NetworkScanner.classify(hostname: nil, vendor: nil, randomized: true, ports: [22], isGateway: false, adbConnect: nil, adbPairing: nil); #expect(r.0 == .unknown) }
    @Test func brandWithoutRandomisationIsMediumAndroid() { let r = NetworkScanner.classify(hostname: nil, vendor: "Samsung Electronics Co.,Ltd", randomized: false, ports: [], isGateway: false, adbConnect: nil, adbPairing: nil); #expect(r.0 == .androidPhone); #expect(r.1 == .medium) }
}
