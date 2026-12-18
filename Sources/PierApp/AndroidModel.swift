import SwiftUI
import AppKit
import PierCore

@MainActor final class AndroidModel: ObservableObject {
    @Published var devices: [AndroidDevice] = []
    @Published var path = "/sdcard"
    @Published var entries: [AndroidEntry] = []
    @Published var storage: AndroidStorage?
    @Published var busy = false
    @Published var note = ""
    @Published var selectedEntry: String?
    @Published var showPair = false
    private var timer: Timer?
    private var currentID: String?

    var adbAvailable: Bool { AndroidADB.adbPath() != nil }

    func start() {
        refreshDevices()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshDevices() } }
    }

    func refreshDevices() {
        guard adbAvailable, !busy else { return }
        Task.detached {
            let d = AndroidADB.devices()
            await MainActor.run { self.devices = d }
        }
    }

    func open(_ d: AndroidDevice, path: String? = nil) {
        guard d.state == .device else { return }
        if currentID != d.id { currentID = d.id; self.path = "/sdcard"; storage = nil }
        if let path { self.path = path }
        busy = true; note = ""
        let p = self.path
        Task.detached {
            let e = AndroidADB.list(d, path: p)
            let st = await MainActor.run { self.storage } ?? AndroidADB.storage(d)
            await MainActor.run { self.entries = e; self.storage = st; self.busy = false; self.selectedEntry = nil }
        }
    }

    func goUp(_ d: AndroidDevice) {
        guard path != "/sdcard", path != "/" else { return }
        open(d, path: (path as NSString).deletingLastPathComponent)
    }

    func download(_ d: AndroidDevice, entry: AndroidEntry) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = "Choose where to save \(entry.name)"; panel.prompt = "Save here"
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        busy = true; note = "Downloading \(entry.name)..."
        Task.detached {
            let err = AndroidADB.pull(d, remote: entry.path, to: dir.path)
            await MainActor.run { self.busy = false; self.note = err == nil ? "Saved \(entry.name) to \(dir.lastPathComponent)." : "Download failed: \(err!)" }
        }
    }

    func upload(_ d: AndroidDevice) {
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.message = "Choose files or folders to send to \(path)"; panel.prompt = "Send"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls, dest = path
        busy = true; note = "Sending \(urls.count) item(s)..."
        Task.detached {
            var failed: [String] = []
            for u in urls { if let e = AndroidADB.push(d, local: u.path, to: dest) { failed.append(u.lastPathComponent + ": " + e) } }
            await MainActor.run { self.note = failed.isEmpty ? "Sent \(urls.count) item(s)." : "Some items failed: " + failed.joined(separator: "; "); self.busy = false; self.open(d) }
        }
    }

    func importPhotos(_ d: AndroidDevice, remote: String, title: String) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = title; panel.prompt = "Import here"; panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Pictures")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        busy = true; note = "Importing from \(remote)..."
        Task.detached {
            let r = AndroidImport.run(d, remote: remote, local: dir.path + "/Pier-Import")
            await MainActor.run { self.busy = false; self.note = "Imported \(r.imported), already had \(r.skipped), identical duplicates dropped \(r.duplicates)" + (r.failed.isEmpty ? "." : ", \(r.failed.count) failed.") }
        }
    }

    func delete(_ d: AndroidDevice, entry: AndroidEntry) {
        let alert = NSAlert(); alert.messageText = "Delete \(entry.name) from the phone?"; alert.informativeText = "This cannot be undone."
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel"); alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        Task.detached {
            let err = AndroidADB.delete(d, path: entry.path)
            await MainActor.run { self.note = err == nil ? "Deleted \(entry.name)." : "Delete failed: \(err!)"; self.busy = false; self.open(d) }
        }
    }
}

struct AndroidDetailView: View {
    let device: AndroidDevice
    @ObservedObject var model: AndroidModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "smartphone").font(.system(size: 38)).foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.model).font(.largeTitle.bold())
                    Text(device.transport == "wifi" ? "Connected over Wi-Fi (ADB)" : "Connected by USB (ADB)").foregroundStyle(.secondary)
                }
                Spacer()
            }
            if device.state != .device {
                Card { Label(device.state == .unauthorized ? "Unlock the phone and tap Allow on the USB debugging prompt." : "The phone is not ready (\(device.state.rawValue)). Replug it and unlock it.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            } else {
                if let st = model.storage { StorageBar(st: st) }
                HStack {
                    Button { model.goUp(device) } label: { Image(systemName: "chevron.up") }.disabled(model.path == "/sdcard" || model.busy).help("Up one folder")
                    Text(model.path).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    Button { model.importPhotos(device, remote: "/sdcard/DCIM/Camera", title: "Choose where to import camera photos (already imported ones are skipped, identical duplicates are dropped)") } label: { Label("Import photos...", systemImage: "photo.on.rectangle") }.disabled(model.busy)
                    Button { model.importPhotos(device, remote: model.path, title: "Choose where to back up this folder") } label: { Label("Back up this folder...", systemImage: "externaldrive.badge.timemachine") }.disabled(model.busy)
                    Button { model.upload(device) } label: { Label("Send files...", systemImage: "square.and.arrow.up") }.disabled(model.busy)
                    Button { model.open(device) } label: { Image(systemName: "arrow.clockwise") }.disabled(model.busy)
                }
                List(model.entries, selection: $model.selectedEntry) { e in
                    HStack {
                        Image(systemName: e.isDirectory ? "folder.fill" : "doc").foregroundStyle(e.isDirectory ? Theme.brand : .secondary).frame(width: 22)
                        Text(e.name).lineLimit(1)
                        Spacer()
                        if !e.isDirectory { Text(ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)).foregroundStyle(.secondary).font(.callout) }
                        Text(e.modified).foregroundStyle(.secondary).font(.caption).frame(width: 130, alignment: .trailing)
                    }
                    .tag(e.id).contentShape(Rectangle())
                    .onTapGesture(count: 2) { if e.isDirectory { model.open(device, path: e.path) } }
                    .contextMenu {
                        if e.isDirectory { Button("Open") { model.open(device, path: e.path) } }
                        Button("Download...") { model.download(device, entry: e) }
                        Button("Delete...", role: .destructive) { model.delete(device, entry: e) }
                    }
                }.frame(minHeight: 260)
                if let sel = model.entries.first(where: { $0.id == model.selectedEntry }) {
                    HStack { Button("Download \(sel.name)...") { model.download(device, entry: sel) }; Button("Delete...", role: .destructive) { model.delete(device, entry: sel) } }
                }
            }
            if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(24)
        .onAppear { model.open(device) }
    }
}

struct StorageBar: View {
    let st: AndroidStorage
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(st.usedBytes), total: Double(max(st.totalBytes, 1))).tint(Theme.brand)
            Text("\(ByteCountFormatter.string(fromByteCount: st.usedBytes, countStyle: .file)) used of \(ByteCountFormatter.string(fromByteCount: st.totalBytes, countStyle: .file))").font(.caption).foregroundStyle(.secondary)
        }
    }
}

final class PairModel: ObservableObject {
    @Published var hostPort = ""; @Published var code = ""; @Published var result = ""; @Published var busy = false
}
struct PairSheet: View {
    @ObservedObject var android: AndroidModel
    @StateObject private var m = PairModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pair a phone over Wi-Fi").font(.title2.bold())
            Text("On the phone: Settings, Developer options, Wireless debugging, Pair device with pairing code. Type the address and the six-digit code shown there. The code works once and expires in a few minutes.").font(.callout).foregroundStyle(.secondary)
            TextField("Address and port (for example 192.168.1.20:37099)", text: $m.hostPort).textFieldStyle(.roundedBorder)
            TextField("Pairing code", text: $m.code).textFieldStyle(.roundedBorder)
            if !m.result.isEmpty { Text(m.result).font(.callout) }
            HStack { Spacer(); Button("Close") { android.showPair = false }
                Button("Pair") {
                    m.busy = true
                    let hp = m.hostPort, c = m.code
                    Task.detached { let r = AndroidADB.pair(hostPort: hp, code: c); await MainActor.run { m.result = r; m.busy = false; android.refreshDevices() } }
                }.disabled(m.hostPort.isEmpty || m.code.count < 6 || m.busy) }
        }.padding(22).frame(width: 480)
    }
}
