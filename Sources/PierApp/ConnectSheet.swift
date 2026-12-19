import SwiftUI
import PierCore

@MainActor final class ScanModel: ObservableObject {
    @Published var devices: [NetDevice] = []
    @Published var scanning = false
    @Published var status = ""
    @Published var pairTarget: String?          // ip of the device whose pairing code is being entered
    @Published var code = ""
    @Published var manualAddress = ""
    @Published var manualCode = ""
    @Published var result = ""
    @Published var showOthers = false
    @Published var selected: String?            // ip of the row the user picked to try a connection
    @Published var tryPort = "5555"

    func scan() {
        scanning = true; status = "Scanning..."; result = ""
        Task {
            let list = await NetworkScanner.scan(progress: { msg in Task { @MainActor in self.status = msg } })
            devices = list; scanning = false
            let phones = list.filter { $0.kind == .androidPhone || $0.kind == .phoneOrTablet || $0.kind == .applePhone }.count
            status = list.isEmpty ? "No devices found. Is the Mac on Wi-Fi? macOS may have asked for permission to find devices on the local network." : "Found \(list.count) device(s), \(phones) look like phones or tablets."
        }
    }

    func connect(_ d: NetDevice, android: AndroidModel) {
        guard let port = d.adbConnectPort else { return }
        result = "Connecting to \(d.displayName)..."
        Task.detached { let r = AndroidADB.connect(hostPort: "\(d.ip):\(port)"); await MainActor.run { self.result = r; android.refreshDevices() } }
    }
    /// Attempts "adb connect ip:port" for any device the user picked, advertised or not (5555 is the classic tcpip port; Android 11+ wireless debugging uses a random port shown on the phone).
    func tryConnect(_ d: NetDevice, android: AndroidModel) {
        let port = Int(tryPort.trimmingCharacters(in: .whitespaces)) ?? 5555
        result = "Trying \(d.ip):\(port)..."
        Task.detached { let r = AndroidADB.connect(hostPort: "\(d.ip):\(port)"); await MainActor.run { self.result = r.isEmpty ? "No answer from \(d.ip):\(port)." : r; android.refreshDevices() } }
    }
    func pair(_ d: NetDevice, android: AndroidModel) {
        guard let port = d.adbPairingPort ?? Int(tryPort.trimmingCharacters(in: .whitespaces)) else { return }   // not advertised: the port typed in the row (the pairing port shown on the phone)
        let c = code; result = "Pairing..."
        Task.detached { let r = AndroidADB.pair(hostPort: "\(d.ip):\(port)", code: c); await MainActor.run { self.result = r; self.code = ""; self.pairTarget = nil; android.refreshDevices() } }
    }
    func manualPair(android: AndroidModel) {
        let hp = manualAddress, c = manualCode; result = "Pairing..."
        Task.detached { let r = AndroidADB.pair(hostPort: hp, code: c); await MainActor.run { self.result = r; android.refreshDevices() } }
    }
    func manualConnect(android: AndroidModel) {
        let hp = manualAddress; result = "Connecting..."
        Task.detached { let r = AndroidADB.connect(hostPort: hp); await MainActor.run { self.result = r; android.refreshDevices() } }
    }
}

struct ConnectSheet: View {
    @ObservedObject var android: AndroidModel
    @StateObject private var m = ScanModel()

    var shown: [NetDevice] { m.showOthers ? m.devices : m.devices.filter { [.androidPhone, .phoneOrTablet, .applePhone].contains($0.kind) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect a phone over Wi-Fi").font(.title2.bold())
            Text("On the phone: Settings, Developer options, turn on Wireless debugging (the phone and the Mac must be on the same Wi-Fi). Then scan.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Button { m.scan() } label: { Label(m.devices.isEmpty ? "Scan this Wi-Fi network" : "Scan again", systemImage: "dot.radiowaves.left.and.right") }.disabled(m.scanning).buttonStyle(.borderedProminent).tint(Theme.brand)
                if m.scanning { ProgressView().controlSize(.small) }
                Text(m.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Toggle("Show all devices", isOn: $m.showOthers).toggleStyle(.checkbox).font(.callout)
            }
            if !m.devices.isEmpty {
                List {
                    ForEach(shown) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Image(systemName: d.kind.symbol).font(.title2).frame(width: 30).foregroundStyle(d.kind == .androidPhone ? Theme.brand : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.displayName).font(.headline)
                                    Text("\(d.kind.label) - \(d.ip)\(d.vendor.map { " - " + $0 } ?? "")\(d.randomizedMAC ? " - private address" : "")").font(.caption).foregroundStyle(.secondary)
                                    if let e = d.evidence.first { Text(e).font(.caption2).foregroundStyle(.tertiary) }
                                }
                                Spacer()
                                Text(d.confidence.rawValue).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.gray.opacity(0.2)))
                                if d.adbConnectPort != nil { Button("Connect") { m.connect(d, android: android) } }
                                else if d.adbPairingPort != nil { Button("Pair...") { m.pairTarget = d.ip } }
                                else if android.devices.contains(where: { $0.id.hasPrefix(d.ip + ":") }) { Label("Connected", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
                                else if d.kind == .androidPhone || d.kind == .phoneOrTablet { Text("Wireless debugging is not advertised").font(.caption).foregroundStyle(.orange) }
                                Button(m.selected == d.ip ? "Hide" : "Try to connect...") { m.selected = (m.selected == d.ip ? nil : d.ip) }.font(.caption)
                            }
                            if m.selected == d.ip {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack { Text("Port").font(.callout); TextField("5555", text: $m.tryPort).textFieldStyle(.roundedBorder).frame(width: 80)
                                        Button("Connect to \(d.ip)") { m.tryConnect(d, android: android) }.buttonStyle(.borderedProminent).tint(Theme.brand)
                                        Button("Pair with a code...") { m.pairTarget = d.ip } }
                                    Text("Android 11 and later: open Wireless debugging on the phone and use the port shown there (it changes). Older phones: 5555 after \"adb tcpip 5555\" over USB. This only tries to open an ADB session; the phone asks you to allow it.").font(.caption).foregroundStyle(.secondary)
                                }.padding(.leading, 40)
                            }
                            if m.pairTarget == d.ip {
                                HStack { TextField("Six-digit pairing code from the phone", text: $m.code).textFieldStyle(.roundedBorder).frame(width: 260); Button("Pair") { m.pair(d, android: android) }.disabled(m.code.count < 6); Button("Cancel") { m.pairTarget = nil } }.padding(.leading, 40)
                            }
                        }.padding(.vertical, 3).contentShape(Rectangle()).onTapGesture { m.selected = (m.selected == d.ip ? nil : d.ip) }
                    }
                    if shown.isEmpty { Text("No phone-like devices found. Turn on Wireless debugging on the phone, or tick \"Show all devices\".").foregroundStyle(.secondary) }
                }.frame(minHeight: 180, maxHeight: 280)
            }
            DisclosureGroup("Type an address instead") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Address and port, for example 192.168.1.20:37099", text: $m.manualAddress).textFieldStyle(.roundedBorder)
                    HStack { TextField("Pairing code (only for the first pairing)", text: $m.manualCode).textFieldStyle(.roundedBorder).frame(width: 280)
                        Button("Pair") { m.manualPair(android: android) }.disabled(m.manualAddress.isEmpty || m.manualCode.count < 6)
                        Button("Connect") { m.manualConnect(android: android) }.disabled(m.manualAddress.isEmpty) }
                }.padding(.top, 6)
            }
            if !m.result.isEmpty { Text(m.result).font(.callout) }
            Text("The scan only talks to devices on your own network. Phones that use a private Wi-Fi address show no brand; Pier then relies on the Bonjour announcement, the device name and open services.").font(.caption).foregroundStyle(.tertiary)
            HStack { Spacer(); Button("Close") { android.showPair = false }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 640)
    }
}
