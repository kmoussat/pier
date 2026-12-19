import Foundation
import IOBluetooth

/// Pairing with a classic Bluetooth device through IOBluetoothDevicePair. The numeric comparison code is handed to `onConfirm`, which must
/// answer only after the user has compared it with the code on the other device. Nothing is confirmed automatically.
public func btTrace(_ m: String) {   // small file trace for pairing problems (no secrets: no codes, no addresses)
    let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/Pier-bluetooth.log")
    let line = "\(Date()) \(m)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() } else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

public final class BluetoothPairing: NSObject, IOBluetoothDevicePairDelegate, @unchecked Sendable {
    public var onConfirm: (Int) -> Bool = { _ in false }
    public var onFinished: (String?) -> Void = { _ in }       // nil = success, else a readable error
    public var onProgress: (String) -> Void = { _ in }
    private var pair: IOBluetoothDevicePair?

    public func start(address: String) -> Bool {
        guard let dev = IOBluetoothDevice(addressString: address) else { return false }
        pair = IOBluetoothDevicePair(device: dev)
        pair?.delegate = self
        return pair?.start() == kIOReturnSuccess
    }
    public func stop() { pair?.stop(); pair = nil }

    public func devicePairingStarted(_ sender: Any!) { btTrace("pairing started"); onProgress("Pairing started.") }
    public func devicePairingConnecting(_ sender: Any!) { onProgress("Connecting...") }
    public func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        // The dialog must run on the main thread; answer afterwards. Nothing is confirmed unless the user says so.
        btTrace("confirmation requested, main thread \(Thread.isMainThread)")
        let ask = { [weak self] in
            let ok = self?.onConfirm(Int(numericValue)) ?? false
            btTrace("user answered \(ok); sender is pair: \(sender is IOBluetoothDevicePair); own pair present: \(self?.pair != nil)")
            // Reply on the pair object we started, not on whatever the callback passed as sender.
            (self?.pair ?? (sender as? IOBluetoothDevicePair))?.replyUserConfirmation(ok)
            btTrace("reply sent")
        }
        if Thread.isMainThread { ask() } else { DispatchQueue.main.async(execute: ask) }
    }
    public func devicePairingPINCodeRequest(_ sender: Any!) { onProgress("This device asks for a PIN code, which Pier does not support yet. Use System Settings > Bluetooth.") }
    public func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        btTrace("pairing finished, error \(String(error, radix: 16))")
        onFinished(error == kIOReturnSuccess ? nil : "Pairing did not finish (code \(String(error, radix: 16))). The phone and the Mac only wait about 30 seconds for the confirmation, and the phone may also have refused it. Put the phone back in pairing mode and try again, answering quickly.")
    }
}

/// Object Push Profile client: sends one file to a paired phone over an RFCOMM channel using a small hand-written OBEX client
/// (Connect, Put in chunks with Name and Length headers, final End-of-Body, Disconnect). The phone asks its user to accept the file.
/// Call from the main thread; delegates run on the main run loop. `completion` gets nil on success or a readable error.
public final class BluetoothOPP: NSObject, IOBluetoothRFCOMMChannelDelegate, @unchecked Sendable {
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var data = Data()
    private var name = ""
    private var offset = 0
    private var maxPacket = 0x2000
    private var inbox = Data()
    private enum Phase { case idle, sdp, opening, connecting, putting, disconnecting, done }
    private var phase = Phase.idle
    private var completion: ((String?) -> Void)?
    public var progress: (Double) -> Void = { _ in }
    public var status: (String) -> Void = { _ in }

    public func send(file: URL, to address: String, completion: @escaping (String?) -> Void) {
        guard let d = try? Data(contentsOf: file) else { completion("Could not read the file."); return }
        guard let dev = IOBluetoothDevice(addressString: address) else { completion("Unknown device address."); return }
        guard dev.isPaired() else { completion("The phone is not paired with this Mac. Pair it first."); return }
        // A device that macOS still lists as connected may have no live link (the phone showed no ACL); start from a fresh link.
        if dev.isConnected() { _ = dev.closeConnection(); Thread.sleep(forTimeInterval: 0.6) }
        let oc = dev.openConnection()
        if oc != kIOReturnSuccess { completion("Could not reach the phone over Bluetooth (code \(String(oc, radix: 16))). Is it nearby, unlocked, with Bluetooth on?"); return }
        data = d; name = file.lastPathComponent; offset = 0; device = dev; self.completion = completion; phase = .sdp
        status("Looking up the phone's file-receiving service...")
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in if let self, self.phase != .done, self.phase != .putting, self.phase != .disconnecting { self.finish("The phone did not answer in time. Keep it unlocked with Bluetooth on, disconnect and reconnect it, then try again.") } }
        let r = dev.performSDPQuery(self)
        if r != kIOReturnSuccess { finish("Could not query the phone (code \(String(r, radix: 16))). Is Bluetooth on, and is the phone nearby?") }
    }

    @objc public func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard phase == .sdp else { return }
        guard status == kIOReturnSuccess else { finish("The phone did not answer the service query (code \(String(status, radix: 16))). Unlock it and keep Bluetooth on."); return }
        guard let rec = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1105)) else { finish("The phone does not offer file receiving over Bluetooth (Object Push)."); return }
        var chan: BluetoothRFCOMMChannelID = 0
        guard rec.getRFCOMMChannelID(&chan) == kIOReturnSuccess else { finish("Could not find the phone's file-receiving channel."); return }
        phase = .opening; self.status("Opening the connection...")
        var ch: IOBluetoothRFCOMMChannel?
        if device.openRFCOMMChannelAsync(&ch, withChannelID: chan, delegate: self) != kIOReturnSuccess { finish("Could not open a Bluetooth connection to the phone.") }
        channel = ch
    }

    public func rfcommChannelOpenComplete(_ ch: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        guard status == kIOReturnSuccess else { finish("The phone refused the connection (code \(String(status, radix: 16)))."); return }
        phase = .connecting
        write([0x80, 0x00, 0x07, 0x10, 0x00, 0x20, 0x00])   // OBEX Connect: version 1.0, flags 0, max packet 8192
    }

    public func rfcommChannelData(_ ch: IOBluetoothRFCOMMChannel!, data p: UnsafeMutableRawPointer!, length: Int) {
        inbox.append(Data(bytes: p, count: length))
        while inbox.count >= 3 {
            let len = Int(inbox[inbox.startIndex + 1]) << 8 | Int(inbox[inbox.startIndex + 2])
            if inbox.count < len { return }
            let pkt = Array(inbox.prefix(len)); inbox = Data(inbox.dropFirst(len))
            handle(pkt)
        }
    }

    public func rfcommChannelClosed(_ ch: IOBluetoothRFCOMMChannel!) { if phase != .done && phase != .disconnecting { finish("The connection closed before the transfer finished.") } }

    private func handle(_ pkt: [UInt8]) {
        let code = pkt[0]
        switch phase {
        case .connecting:
            guard code == 0xA0 else { finish("The phone refused the file transfer (response \(String(code, radix: 16)))."); return }
            if pkt.count >= 7 { maxPacket = min(0x2000, Int(pkt[5]) << 8 | Int(pkt[6])) }
            phase = .putting; status("Waiting for the phone to accept the file: pull down its notifications and tap Accept within about 30 seconds...")
            sendChunk(first: true)
        case .putting:
            if code == 0x90 { sendChunk(first: false) }                  // Continue
            else if code == 0xA0 { progress(1); phase = .disconnecting; write([0x81, 0x00, 0x03]); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.finish(nil) } }   // Success
            else if code == 0xC3 || code == 0xC1 || code == 0xC0 { finish("The phone declined the file.") }
            else { finish("The phone stopped the transfer (response \(String(code, radix: 16))).") }
        default: break
        }
    }

    private func header(_ id: UInt8, _ payload: [UInt8]) -> [UInt8] { [id, UInt8((payload.count + 3) >> 8), UInt8((payload.count + 3) & 0xFF)] + payload }

    private func sendChunk(first: Bool) {
        var headers: [UInt8] = []
        if first {
            var n: [UInt8] = []; for u in name.utf16 { n += [UInt8(u >> 8), UInt8(u & 0xFF)] }; n += [0, 0]
            headers += header(0x01, n)
            let l = UInt32(data.count); headers += [0xC3, UInt8(l >> 24), UInt8((l >> 16) & 0xFF), UInt8((l >> 8) & 0xFF), UInt8(l & 0xFF)]
        }
        let room = maxPacket - 3 - headers.count - 3
        let remaining = data.count - offset
        let take = max(0, min(room, remaining))
        let isLast = take == remaining
        let body = [UInt8](data[offset..<(offset + take)])
        headers += header(isLast ? 0x49 : 0x48, body)
        offset += take
        progress(Double(offset) / Double(max(1, data.count)))
        let op: UInt8 = isLast ? 0x82 : 0x02
        write([op, UInt8((headers.count + 3) >> 8), UInt8((headers.count + 3) & 0xFF)] + headers)
    }

    private func write(_ bytes: [UInt8]) {
        var b = bytes; guard let ch = channel else { return }
        var off = 0; let mtu = max(20, Int(ch.getMTU()))
        while off < b.count { let n = min(mtu, b.count - off); _ = b.withUnsafeMutableBytes { ch.writeSync($0.baseAddress!.advanced(by: off), length: UInt16(n)) }; off += n }
    }

    private func finish(_ error: String?) {
        guard phase != .done else { return }
        phase = .done; channel?.close(); device?.closeConnection()
        let c = completion; completion = nil; c?(error)
    }
}

/// Disconnect and forget (unpair) a classic Bluetooth device. Disconnect uses the public closeConnection. macOS has no public API to remove a
/// pairing: Forget calls the undocumented `remove` method of IOBluetoothDevice (the same thing System Settings does), only when the class
/// responds to it, and verifies the result; if it did not work the caller is told to use System Settings > Bluetooth.
public enum BluetoothManage {
    public static func disconnect(address: String) -> String? {
        guard let d = IOBluetoothDevice(addressString: address) else { return "Unknown device." }
        guard d.isConnected() else { return nil }
        let r = d.closeConnection()
        return r == kIOReturnSuccess ? nil : "Could not disconnect (code \(String(r, radix: 16)))."
    }

    public static func isPaired(address: String) -> Bool { IOBluetoothDevice(addressString: address)?.isPaired() ?? false }

    public static func forget(address: String) -> String? {
        guard let d = IOBluetoothDevice(addressString: address), d.isPaired() else { return "That device is not paired with this Mac." }
        if d.isConnected() { _ = d.closeConnection() }
        let sel = Selector(("remove"))
        guard d.responds(to: sel) else { return "This macOS version does not allow Pier to forget devices. Use System Settings > Bluetooth." }
        _ = d.perform(sel)
        for _ in 0..<10 { if !(IOBluetoothDevice(addressString: address)?.isPaired() ?? false) { return nil }; Thread.sleep(forTimeInterval: 0.2) }
        return "macOS kept the pairing. Use System Settings > Bluetooth to forget it."
    }
}
