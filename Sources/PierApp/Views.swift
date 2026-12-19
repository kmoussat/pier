import SwiftUI
import AppKit
import PierCore

/// Tiny observable flag: the CLT toolchain has no SwiftUI macro plugin, so @State is avoided.
final class Flag: ObservableObject { @Published var on = false }

struct StatusDot: View {
    let s: LayerStatus
    var color: Color { switch s { case .ok: .green; case .warning: .orange; case .failed: .red; default: .gray } }
    var body: some View { Circle().fill(color).frame(width: 9, height: 9).accessibilityLabel(Text(s.rawValue)) }
}

struct DeviceRow: View {
    let dx: Diagnosis
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.fill").font(.title2).foregroundStyle(dx.verdict.code.severity.color).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(dx.device.name).font(.headline).lineLimit(1)
                Text(dx.verdict.headline).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }.padding(.vertical, 4)
    }
}

struct StatusBanner: View {
    let dx: Diagnosis
    var body: some View {
        let sev = dx.verdict.code.severity
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: sev.symbol).font(.system(size: 34)).foregroundStyle(sev.color)
            VStack(alignment: .leading, spacing: 6) {
                Text(dx.verdict.headline).font(.title2.bold())
                Text(dx.verdict.explanation).fixedSize(horizontal: false, vertical: true)
                Text("Confidence: \(dx.verdict.confidence.rawValue)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(sev.color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(sev.color.opacity(0.35)))
    }
}

struct DetailView: View {
    let dx: Diagnosis
    @ObservedObject var model: DiagModel
    @StateObject private var checks = Flag()
    @StateObject private var tools = ToolsModel()

    private var mountablePartition: (String, FSKind)? {
        guard !dx.device.isMounted, dx.verdict.code != .blockedByPolicy, dx.verdict.code != .likelyBlockedByPolicy else { return nil }
        for p in dx.device.bsdNames where p.hasPrefix("disk") && p.filter({ $0 == "s" }).count >= 2 { if let k = FSDetect.kind(of: p) { return (p, k) } }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                StatusBanner(dx: dx)
                if !dx.verdict.actions.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("What you can do").font(.headline)
                            ForEach(dx.verdict.actions, id: \.self) { Label($0, systemImage: "arrow.right.circle").labelStyle(.titleAndIcon) }
                        }
                    }
                }
                actions
                ToolsCard(dx: dx, tools: tools)
                if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary) }
                DisclosureGroup(isExpanded: $checks.on) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(dx.layers) { l in
                            HStack(alignment: .top, spacing: 10) {
                                StatusDot(s: l.status).padding(.top, 5)
                                VStack(alignment: .leading, spacing: 2) { Text(l.title).bold(); Text(l.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }.padding(.top, 8)
                } label: { Text("Technical checks").font(.headline) }
            }.padding(24)
        }
        .sheet(isPresented: $tools.showOutput) { OutputSheet(tools: tools) }
        .sheet(isPresented: $tools.showFormat) { FormatSheet(dx: dx, tools: tools) }
        .sheet(isPresented: $tools.showVault) { VaultSheet(dx: dx, tools: tools) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let mp = dx.device.mountPoints.first else { return false }
            for p in providers { _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in tools.copyFiles([url], to: mp) } } } }
            return true
        }
    }

    var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "externaldrive.fill").font(.system(size: 40)).foregroundStyle(Theme.brand)
            VStack(alignment: .leading, spacing: 3) {
                Text(dx.device.name).font(.largeTitle.bold())
                Text("\(dx.device.vendorName.isEmpty ? "USB" : dx.device.vendorName) - \(dx.device.speed) - \(dx.device.transportName)").foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    let fam = model.familiarity[dx.id] ?? .seen
                    Text(fam == .new ? "New device" : (fam == .trusted ? "Trusted" : "Seen before")).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill((fam == .new ? Color.orange : (fam == .trusted ? Color.green : Color.gray)).opacity(0.2)))
                    Button(fam == .trusted ? "Stop trusting" : "Trust this device") { model.setTrusted(dx, fam != .trusted) }.buttonStyle(.link).font(.caption)
                    if let allowed = OrganisationPolicy.isAllowed(dx.device, list: OrganisationPolicy.allowList()) { Text(allowed ? "Allowed by your organisation" : "Not on your organisation's allow list").font(.caption).foregroundStyle(allowed ? .green : .orange) }
                }
            }
        }
    }

    var actions: some View {
        HStack(spacing: 10) {
            if let (part, kind) = mountablePartition {
                Button { model.mount(dx, partition: part, kind: kind) } label: { Label("Mount \(kind == .ntfs ? "NTFS" : "ext") read/write", systemImage: "square.and.arrow.down.on.square") }
                    .buttonStyle(.borderedProminent).tint(Theme.brand)
                    .disabled(model.busy || model.helperState != .enabled || !MountEngine.fuseInstalled())
            }
            Button { model.deepCheck(dx) } label: { Label("Run deep check", systemImage: "waveform.path.ecg") }.disabled(model.busy || dx.deep != nil)
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Report.text(dx), forType: .string) } label: { Label("Copy diagnostics", systemImage: "doc.on.doc") }
            if model.busy { ProgressView().controlSize(.small) }
            Spacer()
        }
    }
}

struct EmptyState: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("No USB storage device").font(.title2.bold())
            Text("Plug in a drive or a stick and Pier will check it, explain what it finds, and help you use it.").multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 360)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HelperFooter: View {
    @ObservedObject var model: DiagModel
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(model.helperState == .enabled && model.helperReachable ? Color.green : Color.orange).frame(width: 8, height: 8)
            Text(model.helperState != .enabled ? "Helper off" : (model.helperReachable ? "Helper active" : "Helper not responding")).font(.caption).foregroundStyle(.secondary)
            Spacer()
            if model.helperState != .enabled { Button("Enable") { model.enableHelper() }.controlSize(.small) }
            else if !model.helperReachable { Button("Repair") { model.repairHelper() }.controlSize(.small) }
        }.padding(10)
    }
}

struct ContentView: View {
    @ObservedObject var model: DiagModel
    @ObservedObject var android: AndroidModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("developerMode") private var developerModeSetting = false
    private var developerMode: Bool { developerModeSetting || CommandLine.arguments.contains("--dev-image") }   // the launch flag never changes the saved setting
    @StateObject private var dev = DevImageModel()
    @StateObject private var bt = BluetoothModel()
    var body: some View {
        VStack(spacing: 0) {   // the banner sits under the title bar so it never covers content
            if developerMode { DeveloperBanner() }
            mainContent
        }
    }

    @ViewBuilder private var mainContent: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $model.selection) {
                    Section("Devices") {
                        ForEach(model.diagnoses) { DeviceRow(dx: $0).tag($0.id) }
                    }
                    if developerMode {
                        Section("Test images (developer mode)") {
                            ForEach(dev.images, id: \.self) { p in
                                HStack(spacing: 10) { Image(systemName: "externaldrive.badge.checkmark").font(.title2).foregroundStyle(.secondary).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) { Text((p as NSString).lastPathComponent).font(.headline).lineLimit(1); Text(DevImageModel.kind(of: p).label).font(.caption).foregroundStyle(.secondary) } }.padding(.vertical, 4).tag("image:" + p)
                            }
                            Button("Open a disk image...") { dev.add() }.buttonStyle(.link).font(.caption)
                        }
                    }
                    Section("Bluetooth") {
                        HStack(spacing: 10) {
                            Image(systemName: "dot.radiowaves.left.and.right").font(.title2).foregroundStyle(Theme.brand).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) { Text("Nearby devices").font(.headline); Text(bt.radio.lowercased() == "on" ? "\(bt.devices.filter { $0.paired }.count) paired" : "Bluetooth is \(bt.radio.lowercased())").font(.caption).foregroundStyle(.secondary) }
                        }.padding(.vertical, 4).tag("bluetooth")
                    }
                    Section("Android") {
                        ForEach(android.devices) { d in
                            HStack(spacing: 10) {
                                Image(systemName: "smartphone").font(.title2).foregroundStyle(d.state == .device ? Color.green : Color.orange).frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) { Text(d.model).font(.headline).lineLimit(1); Text(d.state == .device ? (d.transport == "wifi" ? "Ready (Wi-Fi)" : "Ready (USB)") : "Needs your approval").font(.caption).foregroundStyle(.secondary) }
                            }.padding(.vertical, 4).tag("android:" + d.id)
                        }
                        Button("Connect over Wi-Fi...") { android.showPair = true }.buttonStyle(.link).font(.caption)
                        if android.devices.isEmpty { Text(android.adbAvailable ? "Turn on USB debugging to connect a phone." : "Install Android platform-tools to connect a phone.").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Divider()
                HelperFooter(model: model)
            }.navigationSplitViewColumnWidth(min: 230, ideal: 260)
        } detail: {
            if let sel = model.selection, sel.hasPrefix("android:"), let d = android.devices.first(where: { "android:" + $0.id == sel }) { AndroidDetailView(device: d, model: android).id(d.id) }
            else if model.selection == "bluetooth" { BluetoothView(model: bt) }
            else if let sel = model.selection, sel.hasPrefix("image:") { DevImageView(path: String(sel.dropFirst(6)), dev: dev).id(sel) }
            else if let dx = model.diagnoses.first(where: { $0.id == model.selection }) { DetailView(dx: dx, model: model) } else { EmptyState() }
        }
        .sheet(isPresented: $android.showPair) { ConnectSheet(android: android) }
        .navigationTitle(developerMode ? "Pier - Developer Mode" : "Pier")
        .frame(minWidth: 820, minHeight: 520)
        .onAppear { VMRead.cleanOldImages(); model.start(); android.start(); bt.refreshRadio()
            if let i = CommandLine.arguments.firstIndex(of: "--dev-image"), i + 1 < CommandLine.arguments.count { dev.images.append(CommandLine.arguments[i + 1]); let sel = "image:" + CommandLine.arguments[i + 1]; Task { try? await Task.sleep(nanoseconds: 1_500_000_000); model.selection = sel } }
            if CommandLine.arguments.contains("--open-connect") { android.showPair = true }
            if CommandLine.arguments.contains("--select-bluetooth") { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); model.selection = "bluetooth" } }
            if CommandLine.arguments.contains("--open-about") { openWindow(id: "about") }; if CommandLine.arguments.contains("--open-settings") { openSettings() }
            if CommandLine.arguments.contains("--select-android") { Task { try? await Task.sleep(nanoseconds: 3_500_000_000); if let d = android.devices.first { model.selection = "android:" + d.id } } } }
        .toolbar { ToolbarItem { Button { model.refresh(force: true) } label: { Label("Refresh", systemImage: "arrow.clockwise") } } }
    }
}


/// Shown whenever developer mode is on, so nobody mistakes a test session for normal use.
struct DeveloperBanner: View {
    @AppStorage("developerMode") private var developerMode = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hammer.fill")
            Text("DEVELOPER MODE").font(.caption.bold()).tracking(1)
            Text("Disk images stand in for devices. Real devices blocked by a policy stay blocked.").font(.caption).lineLimit(1)
            Spacer()
            Button("Turn off") { developerMode = false }.buttonStyle(.link).font(.caption.bold()).foregroundStyle(.black)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.orange, ignoresSafeAreaEdges: [])   // do not paint the title bar area behind the window buttons
        .foregroundStyle(.black)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Developer mode is on")
    }
}
