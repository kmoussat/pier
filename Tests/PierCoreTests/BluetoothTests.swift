import Testing
@testable import PierCore

@Suite struct BluetoothTests {
    @Test func classOfDevice() {
        #expect(BluetoothClassifier.kind(classOfDevice: 0x5A020C) == .phone)        // smart phone
        #expect(BluetoothClassifier.kind(classOfDevice: 0x240404) == .headphones)   // wearable headset
        #expect(BluetoothClassifier.kind(classOfDevice: 0x002540) == .keyboard)     // peripheral, keyboard
        #expect(BluetoothClassifier.kind(classOfDevice: 0x002580) == .mouse)        // peripheral, pointing device
        #expect(BluetoothClassifier.kind(classOfDevice: 0) == nil)
    }
    @Test func appearanceAndNames() {
        #expect(BluetoothClassifier.kind(appearance: 0x03C1) == .keyboard)
        #expect(BluetoothClassifier.kind(appearance: 0x03C2) == .mouse)
        #expect(BluetoothClassifier.kind(appearance: 0x0040) == .phone)
        #expect(BluetoothClassifier.kind(fromName: "Pixel 9 Pro") == .phone)
        #expect(BluetoothClassifier.kind(fromName: "Studio Wireless") == .headphones)
        #expect(BluetoothClassifier.company(id: 0x004C) == "Apple")
    }
    @Test func securityNote() {
        func dev(_ k: BTKind, paired: Bool, days: Int? = nil) -> BTDevice {
            BTDevice(id: "x", name: "x", address: nil, kind: k, confidence: .low, paired: paired, connected: false, rssi: nil, company: nil, lastSeenDaysAgo: days, transport: "classic", evidence: [])
        }
        #expect(BluetoothClassifier.securityNote(for: dev(.keyboard, paired: false)) != nil)
        #expect(BluetoothClassifier.securityNote(for: dev(.keyboard, paired: true, days: 10)) == nil)
        #expect(BluetoothClassifier.securityNote(for: dev(.mouse, paired: true, days: 400)) != nil)
        #expect(BluetoothClassifier.securityNote(for: dev(.headphones, paired: false)) == nil)
    }
}

@Suite struct VMReadTests {
    @Test func parsesGuestReport() {
        let r = VMRead.parse(["sha256": "ab", "bytes": 100, "filesystem": "ntfs", "files": 3, "officialSignatures": true,
                              "findings": ["autorunInf": 1, "doubleExtension": 0, "executables": 2, "scripts": 0, "archives": 0, "malwareSignatures": 0], "malware": []])
        #expect(r.filesystem == "ntfs"); #expect(r.autorun == 1)
        #expect(r.verdict.contains("Suspicious"))
        let clean = VMRead.parse(["findings": [:]]); #expect(clean.verdict == "Nothing suspicious found.")
    }
}

@Suite struct AndroidDedupeTests {
    @Test func dropsBonjourDuplicate() {
        let a = AndroidDevice(id: "192.168.1.16:46115", state: .device, model: "Pixel 9 Pro", transport: "wifi")
        let b = AndroidDevice(id: "adb-ABC._adb-tls-connect._tcp", state: .device, model: "Pixel 9 Pro", transport: "wifi")
        let usb = AndroidDevice(id: "47151FDAP", state: .device, model: "Pixel 9 Pro", transport: "usb")
        #expect(AndroidADB.dedupe([a, b]).map(\.id) == ["192.168.1.16:46115"])
        #expect(AndroidADB.dedupe([b]).count == 1)          // only the Bonjour entry: keep it
        #expect(AndroidADB.dedupe([usb, a, b]).count == 2)  // a USB entry is a different transport and stays
    }
}

@Suite struct VMEntryTests {
    @Test func flagsFromNames() {
        #expect(VMEntry.flags(for: "autorun.inf", malwarePaths: []) == [.autorun])
        #expect(VMEntry.flags(for: "docs/invoice.pdf.exe", malwarePaths: []).contains(.disguised))
        #expect(VMEntry.flags(for: "a.txt", malwarePaths: ["a.txt"]) == [.malware])
        #expect(VMEntry.flags(for: "photo.jpg", malwarePaths: []).isEmpty)
        #expect(VMEntry.flags(for: "tools/run.sh", malwarePaths: []) == [.script])
    }
    @Test func parsesEntries() {
        let r = VMRead.parse(["findings": [:], "malware": ["x/bad.txt => Sig FOUND"], "truncated": true,
                              "entries": [["p": "x/bad.txt", "s": 5], ["p": "ok.txt", "s": 7]]])
        #expect(r.entries.count == 2); #expect(r.entries[0].flags == [.malware]); #expect(r.truncated)
    }
}
