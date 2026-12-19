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
