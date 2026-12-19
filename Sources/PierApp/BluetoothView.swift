import SwiftUI
import AppKit
import PierCore

@MainActor final class BluetoothModel: ObservableObject {
    @Published var devices: [BTDevice] = []
    @Published var radio = "unknown"
    @Published var scanning = false
    @Published var status = ""
    @Published var showUnnamed = false
    private var scanner: BluetoothLiveScan?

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
            List {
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
                            Text(d.confidence.rawValue).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.gray.opacity(0.2)))
                        }
                        if let n = BluetoothClassifier.securityNote(for: d) {
                            Label(n, systemImage: "exclamationmark.shield").font(.caption).foregroundStyle(.orange).padding(.leading, 40)
                        }
                    }.padding(.vertical, 3)
                }
                if model.shown.isEmpty { Text("No devices yet. Press Scan.").foregroundStyle(.secondary) }
            }.frame(minHeight: 220)
            Text("Pier only lists devices and explains what they are; it does not pair or send anything without you asking. Low Energy devices use rotating addresses, so unnamed ones stay unidentified. Sending a file to a phone over Bluetooth (OPP) is planned and needs the phone paired first.")
                .font(.caption).foregroundStyle(.tertiary)
        }.padding(24)
    }
}
