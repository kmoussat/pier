import SwiftUI
import AppKit
import PierCore

@MainActor final class BluetoothModel: ObservableObject {
    @Published var devices: [BTDevice] = []
    @Published var radio = "unknown"
    @Published var scanning = false
    @Published var status = ""
    @Published var showUnnamed = false
    @Published var activity = ""
    @Published var progress: Double?
    private var scanner: BluetoothLiveScan?
    private var pairing: BluetoothPairing?
    private var opp: BluetoothOPP?

    /// Pairing: the numeric code shown here must match the one on the phone; Pier asks you and never confirms by itself.
    func pair(_ d: BTDevice) {
        // Programmatic pairing (IOBluetoothDevicePair) did not reliably deliver the Mac's confirmation to the system in tests; the phone-started
        // pairing with macOS's own dialog worked. Default to guidance; the programmatic path stays available in developer mode.
        if !UserDefaults.standard.bool(forKey: "developerMode") {
            activity = "Pairing works best when the phone starts it. On \(d.name), keep Bluetooth settings open (Pair new device) and tap this Mac's name. macOS then shows a pairing request: check that the number matches the phone, then confirm on both within 30 seconds."
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)   // opening it also makes the Mac discoverable
            return
        }
        guard let a = d.address else { return }
        let p = BluetoothPairing(); pairing = p; activity = "Pairing with \(d.name)... watch the phone for a pairing request."
        p.onProgress = { [weak self] m in Task { @MainActor in self?.activity = m } }
        p.onConfirm = { code in
            let alert = NSAlert(); alert.messageText = "Pair with \(d.name)?"
            alert.informativeText = String(format: "Check that the phone shows the same code: %06d.\nOnly pair if the codes match and you started this pairing.\nAnswer within about 30 seconds, or the pairing times out.", code)
            alert.addButton(withTitle: "The codes match, pair"); alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
        p.onFinished = { [weak self] err in Task { @MainActor in self?.activity = err ?? "Paired with \(d.name)."; self?.pairing = nil; self?.refreshRadio() } }
        if !p.start(address: a) { activity = "Could not start pairing. Make sure the phone is in pairing mode (Bluetooth settings open) and scan again." }
    }

    func disconnect(_ d: BTDevice) {
        guard let a = d.address else { return }
        activity = BluetoothManage.disconnect(address: a) ?? "Disconnected \(d.name)."
        Task { try? await Task.sleep(nanoseconds: 800_000_000); refreshRadio() }
    }

    /// Forget removes the pairing from this Mac only; the other device keeps its own entry until you remove it there too.
    func forget(_ d: BTDevice) {
        guard let a = d.address else { return }
        let alert = NSAlert(); alert.messageText = "Forget \(d.name)?"
        alert.informativeText = "This Mac will no longer be paired with it, and you will have to pair again to use it. The device itself keeps its own pairing entry until you also remove this Mac there."
        alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Forget")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        activity = BluetoothManage.forget(address: a) ?? "Forgot \(d.name). Remove this Mac from the device's Bluetooth settings too."
        devices.removeAll { $0.address == a && $0.paired }
        Task { try? await Task.sleep(nanoseconds: 800_000_000); refreshRadio() }
    }

    /// Send one file to a paired phone (Object Push). The phone asks you to accept it.
    func send(_ d: BTDevice) {
        guard let a = d.address else { return }
        var chosen: URL?
        if let i = CommandLine.arguments.firstIndex(of: "--bt-test-file"), i + 1 < CommandLine.arguments.count { chosen = URL(fileURLWithPath: CommandLine.arguments[i + 1]) }   // test hook: skips the file panel
        else {
            let panel = NSOpenPanel(); panel.message = "Choose a file to send to \(d.name) over Bluetooth (slow: about 1-2 Mbit/s, fine for photos and documents)"
            if panel.runModal() == .OK { chosen = panel.url }
        }
        guard let url = chosen else { return }
        let o = BluetoothOPP(); opp = o; progress = 0; activity = "Sending \(url.lastPathComponent) to \(d.name)..."
        o.status = { [weak self] m in Task { @MainActor in self?.activity = m } }
        o.progress = { [weak self] f in Task { @MainActor in self?.progress = f } }
        o.send(file: url, to: a) { [weak self] err in Task { @MainActor in self?.progress = nil; self?.activity = err ?? "Sent \(url.lastPathComponent) to \(d.name)."; self?.opp = nil } }
    }

    /// system_profiler takes a second or two, so it never runs on the main thread.
    func refreshRadio() {
        Task.detached { let r = BluetoothScanner.radioState(); await MainActor.run { self.radio = r; if !self.scanning { self.devices = BluetoothScanner.paired() } } }
    }

    func scan(seconds: Double = 10) {
        guard !scanning else { return }
        if radio.lowercased() != "on" && radio != "unknown" { status = "Bluetooth is \(radio.lowercased()). Turn it on in System Settings > Bluetooth."; return }
        scanning = true; status = "Looking for nearby devices (\(Int(seconds)) seconds)..."
        let s = BluetoothLiveScan(); scanner = s
        s.log = { [weak self] m in Task { @MainActor in if m.contains("permission denied") { self?.status = "Pier has no Bluetooth permission. Allow it in System Settings > Privacy & Security > Bluetooth." } } }
        s.start(classicSeconds: Int(seconds))
        Task {
            for _ in 0..<Int(seconds * 2) { try? await Task.sleep(nanoseconds: 500_000_000); devices = s.snapshot() }
            s.stop(); devices = s.snapshot(); scanning = false
            if !status.contains("permission") { status = "Found \(devices.filter { !$0.paired }.count) nearby and \(devices.filter { $0.paired }.count) paired device(s)." }
        }
    }

    var shown: [BTDevice] { showUnnamed ? devices : devices.filter { $0.paired || $0.name != "(no name)" || $0.kind != .unknown } }
}

struct BluetoothView: View {
    @ObservedObject var model: BluetoothModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 38)).foregroundStyle(Theme.brand).frame(width: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bluetooth").font(.title.bold())
                    Text("Radio: \(model.radio.lowercased())").foregroundStyle(model.radio.lowercased() == "on" ? Color.green : Color.orange)
                }
                Spacer()
            }
            HStack {
                Button { model.scan() } label: { Label(model.scanning ? "Scanning..." : "Scan for nearby devices", systemImage: "magnifyingglass") }
                    .buttonStyle(.borderedProminent).tint(Theme.brand).disabled(model.scanning)
                if model.scanning { ProgressView().controlSize(.small) }
                Button { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!) } label: { Label("Bluetooth settings", systemImage: "gearshape") }
                Spacer()
                Toggle("Show unnamed devices", isOn: $model.showUnnamed).toggleStyle(.checkbox).font(.callout)
            }
            if !model.status.isEmpty { Text(model.status).font(.callout).foregroundStyle(.secondary) }
            if !model.activity.isEmpty || model.progress != nil {
                VStack(alignment: .leading, spacing: 4) { Text(model.activity).font(.callout); if let p = model.progress { ProgressView(value: p) } }
                    .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Theme.brand.opacity(0.12)))
            }
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
                ForEach(model.shown) { d in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 10) {
                            Image(systemName: d.kind.symbol).font(.title2).frame(width: 30).foregroundStyle(d.paired ? Theme.brand : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name).font(.headline)
                                Text("\(d.kind.label) - \(d.paired ? "paired" : "nearby")\(d.connected ? ", connected" : "") - \(d.transport == "LE" ? "Low Energy" : "classic")\(d.company.map { " - " + $0 } ?? "")").font(.caption).foregroundStyle(.secondary)
                                if let e = d.evidence.first(where: { $0 != "paired with this Mac" }) { Text(e).font(.caption2).foregroundStyle(.tertiary) }
                            }
                            Spacer()
                            if let r = d.rssi { Label("\(r) dBm", systemImage: r > -60 ? "wifi" : "wifi.exclamationmark").font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon) }
                            if d.transport == "classic", d.address != nil {
                                if d.paired {
                                    if d.kind == .phone || d.kind == .unknown { Button("Send file...") { model.send(d) }.font(.caption) }
                                    if d.connected { Button("Disconnect") { model.disconnect(d) }.font(.caption) }
                                    Button("Forget...") { model.forget(d) }.font(.caption)
                                }
                                else { Button("Pair...") { model.pair(d) }.font(.caption) }
                            }
                            Text(d.confidence.rawValue).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.gray.opacity(0.2)))
                        }
                        if let n = BluetoothClassifier.securityNote(for: d) {
                            Label(n, systemImage: "exclamationmark.shield").font(.caption).foregroundStyle(.orange).padding(.leading, 40)
                        }
                    }.padding(.vertical, 8)
                    Divider()
                }
                if model.shown.isEmpty { Text("No devices yet. Press Scan.").foregroundStyle(.secondary).padding(.vertical, 8) }
              }.padding(.horizontal, 6)
            }.frame(minHeight: 220).background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.08)))
            Text("Pier only lists devices and explains what they are; it does not pair or send anything without you asking. Low Energy devices use rotating addresses, so unnamed ones stay unidentified. To send a file, pair the phone first (put it in pairing mode: Bluetooth settings open), then use Send file on its row. The phone asks you to accept it.")
                .font(.caption).foregroundStyle(.tertiary)
        }.padding(24)
    }
}
