import SwiftUI
import AppKit
import PierCore

/// State and actions for the per-device Tools card (eject, capacity test, clean, format, repair, rescue, IT report, vault, analysis).
@MainActor final class ToolsModel: ObservableObject {
    @Published var running = false
    @Published var progress: Double?
    @Published var status = ""
    @Published var outputTitle = ""
    @Published var output = ""
    @Published var showOutput = false
    @Published var explorerReport: VMReadReport? { didSet { if let old = oldValue?.imagePath, old != explorerReport?.imagePath { try? FileManager.default.removeItem(atPath: old) } } }
    @Published var showFormat = false
    @Published var showVault = false
    @Published var showPair = false

    func show(_ title: String, _ text: String, report: VMReadReport? = nil) { outputTitle = title; output = text; explorerReport = report; showOutput = true }

    func eject(_ dx: Diagnosis) {
        guard let whole = dx.device.bsdNames.compactMap({ SafeEject.wholeDisk(of: $0) }).first else { status = "No disk to eject."; return }
        running = true; status = "Ejecting \(dx.device.name)..."
        let mps = dx.device.mountPoints
        Task.detached {
            let r = SafeEject.eject(wholeDisk: whole, extraMountPoints: mps)
            await MainActor.run { self.running = false; self.status = r.message; if r.ok { NSSound(named: "Glass")?.play() } }
        }
    }

    func capacityTest(_ dx: Diagnosis, full: Bool) {
        guard let vol = dx.device.mountPoints.first else { status = "Mount the device first."; return }
        running = true; progress = 0; status = full ? "Full test: writing and verifying all free space..." : "Quick test..."
        let link = dx.device.speed
        Task.detached {
            let r = CapacityTest.run(volume: vol, fraction: full ? 1.0 : 0.02, maxBytes: full ? .max : 1 << 30) { p in Task { @MainActor in self.progress = p } }
            await MainActor.run {
                self.running = false; self.progress = nil; self.status = ""
                guard let r else { self.show("Capacity and speed test", "The test could not run. The volume must be mounted, writable and have free space."); return }
                self.show("Capacity and speed test", "Tested \(ByteCountFormatter.string(fromByteCount: r.testedBytes, countStyle: .file))\nWrite: \(Int(r.writeMBps)) MB/s   Read: \(Int(r.readMBps)) MB/s\nBad blocks: \(r.badBlocks) of \(r.totalBlocks)\n\n\(r.verdict)\n\(CapacityTest.speedHint(r, linkSpeed: link))")
            }
        }
    }

    func clean(_ dx: Diagnosis) {
        guard let vol = dx.device.mountPoints.first else { status = "Mount the device first."; return }
        running = true; status = "Looking for macOS leftovers..."
        Task.detached {
            let items = Cleaner.find(in: vol); let total = items.reduce(Int64(0)) { $0 + $1.bytes }
            await MainActor.run {
                self.running = false; self.status = ""
                if items.isEmpty { self.show("Clean for Windows", "Nothing to clean: no .DS_Store, ._ files, .Trashes or similar were found."); return }
                let a = NSAlert(); a.messageText = "Remove \(items.count) macOS leftover item(s)?"; a.informativeText = "\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)) of .DS_Store, ._ files and hidden system folders. Your own files are not touched."
                a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
                if a.runModal() == .alertFirstButtonReturn { let r = Cleaner.remove(items); self.status = "Removed \(r.removed) item(s)." + (r.failed.isEmpty ? "" : " \(r.failed.count) could not be removed.") }
            }
        }
    }

    func analyse(_ dx: Diagnosis) {
        guard let vol = dx.device.mountPoints.first else { status = "Mount the device first."; return }
        running = true; status = "Analysing space..."
        Task.detached {
            let usage = DiskAnalysis.usage(of: vol).prefix(15).map { "\(ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file))\t\($0.name)" }.joined(separator: "\n")
            let dupes = DiskAnalysis.duplicates(in: vol)
            let d = dupes.prefix(10).map { $0.map { ($0 as NSString).lastPathComponent }.joined(separator: " = ") }.joined(separator: "\n")
            await MainActor.run { self.running = false; self.status = ""; self.show("Space analysis", "Largest items\n\(usage)\n\nIdentical files: \(dupes.count) group(s)\n\(d)") }
        }
    }

    func exportReport(_ dx: Diagnosis) {
        let p = NSSavePanel(); p.nameFieldStringValue = "Pier-USB-report.md"; p.message = "Save a one-page report for your IT or security team"
        guard p.runModal() == .OK, let url = p.url else { return }
        let v = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        do { try ITReport.markdown(dx, appVersion: v).write(to: url, atomically: true, encoding: .utf8); status = "Report saved to \(url.lastPathComponent)." } catch { status = "Could not save the report." }
    }

    func rescue(_ dx: Diagnosis) {
        guard let whole = dx.device.bsdNames.compactMap({ SafeEject.wholeDisk(of: $0) }).first else { status = "No disk to image."; return }
        let p = NSSavePanel(); p.nameFieldStringValue = "\(dx.device.name.replacingOccurrences(of: " ", with: "-"))-rescue.img"; p.message = "Where should the read-only image be saved? It needs about as much free space as the drive."
        guard p.runModal() == .OK, let url = p.url else { return }
        try? FileManager.default.removeItem(at: url)   // the panel already confirmed overwrite
        running = true; status = "Reading \(dx.device.name) into an image (read-only)..."
        Task {
            let r = await HelperClient.shared.rescue(source: whole, destination: url.path)
            running = false; status = ""
            if let e = r.error { show("Rescue image", e); return }
            if let d = r.json, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                show("Rescue image", "Saved \(url.lastPathComponent)\nBytes: \(o["bytes"] ?? "?")\nUnreadable ranges: \((o["badRanges"] as? [Any])?.count ?? 0)\nSHA-256: \(o["sha256"] ?? "?")")
            }
        }
    }

    func readInMiniVM(_ dx: Diagnosis) {
        guard let whole = dx.device.bsdNames.compactMap({ SafeEject.wholeDisk(of: $0) }).first else { status = "No disk to read."; return }
        running = true; status = "Copying \(dx.device.name) read-only, then scanning it in the mini-VM (can take a few minutes)..."
        Task {
            let r = await VMRead.read(wholeDisk: whole, deviceName: dx.device.name, keepImage: true)
            running = false; status = ""
            switch r { case .success(let rep): show("Read through the mini-VM", rep.text, report: rep); case .failure(let e): show("Read through the mini-VM", e.localizedDescription) }
        }
    }

    func repair(_ dx: Diagnosis, partition: String, kind: FSKind?) {
        let fs = kind?.rawValue ?? "diskutil"
        let a = NSAlert(); a.messageText = "Check and repair \(partition)?"; a.informativeText = "Pier will run the filesystem checker. It can change data structures on the drive. If the drive holds the only copy of important files, make an image first (Rescue copy)."
        a.addButton(withTitle: "Repair"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        running = true; status = "Repairing..."
        Task { let r = await HelperClient.shared.repair(partition: partition, fs: fs); running = false; status = ""; show("Repair", (r.log ?? "") + (r.error.map { "\n" + $0 } ?? "")) }
    }

    func copyFiles(_ urls: [URL], to dest: String) {
        running = true; progress = 0; status = "Copying with verification..."
        let paths = urls.map { $0.path }
        Task.detached {
            let e = TransferEngine()
            let r = e.copy(paths, to: dest) { p in Task { @MainActor in self.progress = Double(p.bytesDone) / Double(max(p.bytesTotal, 1)) } }
            await MainActor.run { self.running = false; self.progress = nil; self.status = "Copied \(r.copied), skipped \(r.skipped) (identical), verified \(ByteCountFormatter.string(fromByteCount: r.verifiedBytes, countStyle: .file))." + (r.failures.isEmpty ? "" : " Problems: " + r.failures.joined(separator: "; ")) }
        }
    }

    func chooseAndCopy(to dest: String) {
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.prompt = "Copy"; p.message = "Choose files or folders to copy onto the device (each file is checked afterwards)"
        if p.runModal() == .OK { copyFiles(p.urls, to: dest) }
    }
}

final class FormatModel: ObservableObject {
    @Published var use: UseCase = .macAndWindows
    @Published var target: FormatTarget = .exfat
    @Published var label = "PIER"
    @Published var confirm = ""
    @Published var log = ""
    @Published var busy = false
    var advice: FormatAdvice { FormatAdvisor.advise(use: use) }
    func adopt() { target = advice.recommended }
}

struct FormatSheet: View {
    let dx: Diagnosis
    @ObservedObject var tools: ToolsModel
    @StateObject private var m = FormatModel()
    private var whole: String? { dx.device.bsdNames.compactMap { SafeEject.wholeDisk(of: $0) }.first }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Format \(dx.device.name)").font(.title2.bold())
            Picker("I want to use it with", selection: Binding(get: { m.use }, set: { m.use = $0; m.adopt() })) {
                Text("Mac and Windows").tag(UseCase.macAndWindows); Text("Mac only").tag(UseCase.macOnly); Text("Windows only").tag(UseCase.windowsOnly)
                Text("Linux only").tag(UseCase.linuxOnly); Text("Camera, TV or car").tag(UseCase.cameraOrTV); Text("Starting a computer (UEFI)").tag(UseCase.bootable)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Recommended: \(FormatAdvisor.name(m.advice.recommended))").bold()
                ForEach(m.advice.reasons, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.callout) }
                ForEach(m.advice.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
            }
            Picker("Format", selection: $m.target) { ForEach(FormatTarget.allCases, id: \.self) { Text(FormatAdvisor.name($0)).tag($0) } }
            TextField("Name", text: $m.label).textFieldStyle(.roundedBorder)
            Text(FormatAdvisor.summary(target: m.target, label: DiskSafety.cleanLabel(m.label))).foregroundStyle(.red).font(.callout)
            TextField("Type ERASE to confirm", text: $m.confirm).textFieldStyle(.roundedBorder)
            if !m.log.isEmpty { ScrollView { Text(m.log).font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 90) }
            HStack {
                Spacer()
                Button("Close") { tools.showFormat = false }
                Button("Erase and format") {
                    guard let whole else { return }
                    m.busy = true
                    Task { let r = await HelperClient.shared.format(wholeDisk: whole, target: m.target, label: m.label); m.busy = false; m.log = (r.log ?? "") + (r.error.map { "\n" + $0 } ?? "") }
                }.disabled(m.confirm != "ERASE" || m.busy || whole == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 640).onDisappear { tools.explorerReport = nil }
    }
}

final class VaultModel: ObservableObject {
    @Published var name = "Vault"; @Published var size = 2; @Published var pass = ""; @Published var message = ""
}
struct VaultSheet: View {
    let dx: Diagnosis
    @ObservedObject var tools: ToolsModel
    @StateObject private var m = VaultModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Encrypted vault").font(.title2.bold())
            Text("Creates an AES-256 encrypted folder on \(dx.device.name). It can only be opened on a Mac with the passphrase. Keep the passphrase safe: it cannot be recovered.").font(.callout).foregroundStyle(.secondary)
            TextField("Name", text: $m.name).textFieldStyle(.roundedBorder)
            Stepper("Maximum size: \(m.size) GB", value: $m.size, in: 1...512)
            SecureField("Passphrase", text: $m.pass).textFieldStyle(.roundedBorder)
            if !m.message.isEmpty { Text(m.message).font(.callout) }
            HStack { Spacer(); Button("Close") { tools.showVault = false }
                Button("Create") {
                    guard let mp = dx.device.mountPoints.first else { m.message = "Mount the device first."; return }
                    do { let p = try Vault.create(in: mp, name: m.name, sizeGB: m.size, passphrase: m.pass); m.message = "Created \((p as NSString).lastPathComponent)."; m.pass = "" } catch { m.message = error.localizedDescription }
                }.disabled(m.pass.count < 8 || m.name.isEmpty) }
        }.padding(22).frame(width: 440)
    }
}

struct OutputSheet: View {
    @ObservedObject var tools: ToolsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tools.outputTitle).font(.title2.bold())
            if let r = tools.explorerReport { Text("Files on the drive, seen through the mini-VM").font(.headline); VMExplorerView(report: r, imagePath: r.imagePath).frame(height: 320) }
            ScrollView { Text(tools.output).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(minHeight: 160, maxHeight: tools.explorerReport == nil ? 360 : 150)
            HStack { Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tools.output, forType: .string) }; Spacer(); Button("Close") { tools.showOutput = false; tools.explorerReport = nil }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 680).onDisappear { tools.explorerReport = nil }
    }
}

struct ToolsCard: View {
    let dx: Diagnosis
    @ObservedObject var tools: ToolsModel
    var body: some View {
        let mounted = dx.device.isMounted
        let blocked = dx.verdict.code == .blockedByPolicy || dx.verdict.code == .likelyBlockedByPolicy
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tools").font(.headline).accessibilityAddTraits(.isHeader)
                if blocked { Text("This device is blocked by a policy on this Mac, so tools that read or write it are switched off. You can still export a report for your IT team.").font(.callout).foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 8) {
                    Button { tools.eject(dx) } label: { Label("Eject safely", systemImage: "eject") }.disabled(tools.running || blocked || dx.device.bsdNames.isEmpty)
                    Button { tools.chooseAndCopy(to: dx.device.mountPoints.first ?? "") } label: { Label("Copy files (verified)...", systemImage: "doc.on.doc.fill") }.disabled(tools.running || !mounted)
                    Button { tools.capacityTest(dx, full: false) } label: { Label("Test capacity and speed", systemImage: "speedometer") }.disabled(tools.running || !mounted)
                    Button { tools.clean(dx) } label: { Label("Clean for Windows", systemImage: "sparkles") }.disabled(tools.running || !mounted)
                    Button { tools.analyse(dx) } label: { Label("Space and duplicates", systemImage: "chart.pie") }.disabled(tools.running || !mounted)
                    Button { tools.showVault = true } label: { Label("Encrypted vault...", systemImage: "lock.doc") }.disabled(tools.running || !mounted)
                    Button { tools.showFormat = true } label: { Label("Format...", systemImage: "externaldrive.badge.minus") }.disabled(tools.running || blocked || dx.device.bsdNames.isEmpty)
                    Button { if let p = dx.device.bsdNames.first(where: { DiskSafety.isPartition($0) }) { tools.repair(dx, partition: p, kind: FSDetect.kind(of: p)) } } label: { Label("Check and repair...", systemImage: "cross.case") }.disabled(tools.running || blocked || !dx.device.bsdNames.contains(where: { DiskSafety.isPartition($0) }))
                    Button { tools.rescue(dx) } label: { Label("Rescue copy (image)...", systemImage: "lifepreserver") }.disabled(tools.running || blocked || dx.device.bsdNames.isEmpty)
                    Button { tools.readInMiniVM(dx) } label: { Label("Open through mini-VM", systemImage: "shield.lefthalf.filled") }.disabled(tools.running || blocked || dx.device.bsdNames.isEmpty)
                    Button { tools.exportReport(dx) } label: { Label("Export IT report...", systemImage: "square.and.arrow.up") }
                }
                if blocked || dx.device.bsdNames.isEmpty {
                    Label(blocked ? "Open through mini-VM is off: a policy on this Mac blocks this device, and Pier never reads a blocked device, with or without a VM." : "Open through mini-VM is off: macOS did not create a disk for this device, so there is nothing for Pier to copy into the VM. Run the deep check to see whether the device or the Mac is at fault.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let p = tools.progress { ProgressView(value: p) }
                if !tools.status.isEmpty { Text(tools.status).font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}
