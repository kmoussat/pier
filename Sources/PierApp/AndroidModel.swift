import SwiftUI
import AppKit
import PierCore
import UniformTypeIdentifiers
import CoreTransferable

@MainActor final class AndroidModel: ObservableObject {
    @Published var devices: [AndroidDevice] = []
    @Published var path = "/sdcard"
    @Published var entries: [AndroidEntry] = []
    @Published var storage: AndroidStorage?
    @Published var busy = false
    @Published var note = ""
    @Published var selection: Set<String> = []
    @Published var showPair = false
    @Published var filter = ""
    @Published var sortOrder: [KeyPathComparator<AndroidEntry>] = [KeyPathComparator(\AndroidEntry.name)]
    @Published var dropTargeted = false
    @Published var back: [String] = []
    @Published var forward: [String] = []
    static let places: [(String, String, String)] = [("Camera", "/sdcard/DCIM/Camera", "camera"), ("Pictures", "/sdcard/Pictures", "photo"), ("Screenshots", "/sdcard/Pictures/Screenshots", "camera.viewfinder"), ("Download", "/sdcard/Download", "arrow.down.circle"), ("Documents", "/sdcard/Documents", "doc.text"), ("Music", "/sdcard/Music", "music.note"), ("Movies", "/sdcard/Movies", "film"), ("Internal storage", "/sdcard", "internaldrive")]

    var visible: [AndroidEntry] {
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let base = f.isEmpty ? entries : entries.filter { $0.name.lowercased().contains(f) }
        let dirs = base.filter { $0.isDirectory }.sorted(using: sortOrder), files = base.filter { !$0.isDirectory }.sorted(using: sortOrder)
        return dirs + files
    }
    var crumbs: [(name: String, path: String)] {
        var out: [(String, String)] = [("Phone", "/sdcard")]; var acc = "/sdcard"
        for part in path.replacingOccurrences(of: "/sdcard", with: "").split(separator: "/") { acc += "/" + part; out.append((String(part), acc)) }
        return out
    }
    var selectedEntries: [AndroidEntry] { entries.filter { selection.contains($0.id) } }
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

    func open(_ d: AndroidDevice, path: String? = nil, recordHistory: Bool = true) {
        guard d.state == .device else { return }
        if currentID != d.id { currentID = d.id; self.path = "/sdcard"; storage = nil; back = []; forward = [] }
        if let path, path != self.path { if recordHistory { back.append(self.path); forward = [] }; self.path = path }
        busy = true; note = ""
        let p = self.path
        Task.detached {
            let e = AndroidADB.list(d, path: p)
            let st = await MainActor.run { self.storage } ?? AndroidADB.storage(d)
            await MainActor.run { self.entries = e; self.storage = st; self.busy = false; self.selection = []; self.filter = "" }
        }
    }

    func goUp(_ d: AndroidDevice) {
        guard path != "/sdcard", path != "/" else { return }
        open(d, path: (path as NSString).deletingLastPathComponent)
    }
    func goBack(_ d: AndroidDevice) { guard let p = back.popLast() else { return }; forward.append(path); open(d, path: p, recordHistory: false) }
    func goForward(_ d: AndroidDevice) { guard let p = forward.popLast() else { return }; back.append(path); open(d, path: p, recordHistory: false) }

    func downloadSelected(_ d: AndroidDevice) {
        let items = selectedEntries; guard !items.isEmpty else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = "Choose where to save \(items.count) item(s)"; panel.prompt = "Save here"; panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        busy = true; note = "Downloading \(items.count) item(s)..."
        Task.detached {
            var failed: [String] = []
            for (i, e) in items.enumerated() {
                await MainActor.run { self.note = "Downloading \(e.name) (\(i + 1) of \(items.count))..." }
                if let err = AndroidADB.pull(d, remote: e.path, to: dir.path) { failed.append("\(e.name): \(err)") }
            }
            await MainActor.run { self.busy = false; self.note = failed.isEmpty ? "Saved \(items.count) item(s) to \(dir.lastPathComponent)." : "Some downloads failed: " + failed.joined(separator: "; ") }
        }
    }

    func deleteSelected(_ d: AndroidDevice) {
        let items = selectedEntries; guard !items.isEmpty else { return }
        let a = NSAlert(); a.messageText = items.count == 1 ? "Delete \(items[0].name) from the phone?" : "Delete \(items.count) items from the phone?"; a.informativeText = "This cannot be undone."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel"); a.alertStyle = .warning
        guard a.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        Task.detached {
            var failed = 0; for e in items { if AndroidADB.delete(d, path: e.path) != nil { failed += 1 } }
            await MainActor.run { self.note = failed == 0 ? "Deleted \(items.count) item(s)." : "\(failed) item(s) could not be deleted."; self.busy = false; self.open(d, recordHistory: false) }
        }
    }

    func receiveDrop(_ urls: [URL], _ d: AndroidDevice) {
        guard !urls.isEmpty else { return }
        busy = true; note = "Sending \(urls.count) item(s) to \(path)..."
        let dest = path
        Task.detached {
            var failed: [String] = []
            for u in urls { if let e = AndroidADB.push(d, local: u.path, to: dest) { failed.append(u.lastPathComponent + ": " + e) } }
            await MainActor.run { self.note = failed.isEmpty ? "Sent \(urls.count) item(s)." : "Some items failed: " + failed.joined(separator: "; "); self.busy = false; self.open(d, recordHistory: false) }
        }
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

/// Dragging a phone file onto Finder: the file is pulled over ADB when it is dropped.
struct PhoneFile: Transferable {
    let serial: String; let path: String; let name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { item in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pier-drag-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let err = AndroidADB.pull(AndroidDevice(id: item.serial, state: .device, model: "", transport: "usb"), remote: item.path, to: dir.path) { throw NSError(domain: "Pier", code: 1, userInfo: [NSLocalizedDescriptionKey: err]) }
            return SentTransferredFile(dir.appendingPathComponent(item.name))
        }
    }
}
struct PhoneFolder: Transferable {
    let serial: String; let path: String; let name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .folder) { item in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pier-drag-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let err = AndroidADB.pull(AndroidDevice(id: item.serial, state: .device, model: "", transport: "usb"), remote: item.path, to: dir.path) { throw NSError(domain: "Pier", code: 1, userInfo: [NSLocalizedDescriptionKey: err]) }
            return SentTransferredFile(dir.appendingPathComponent(item.name))
        }
    }
}

struct AndroidDetailView: View {
    let device: AndroidDevice
    @ObservedObject var model: AndroidModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "smartphone").font(.system(size: 34)).foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.model).font(.title.bold())
                    Text(device.transport == "wifi" ? "Connected over Wi-Fi (ADB)" : "Connected by USB (ADB)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let st = model.storage { StorageBar(st: st).frame(width: 240) }
            }
            if device.state != .device {
                Card { Label(device.state == .unauthorized ? "Unlock the phone and tap Allow on the USB debugging prompt." : "The phone is not ready (\(device.state.rawValue)). Replug it and unlock it.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            } else {
                places
                navBar
                fileTable
                actionBar
            }
        }
        .padding(20)
        .overlay { if model.dropTargeted { RoundedRectangle(cornerRadius: 10).stroke(Theme.brand, style: StrokeStyle(lineWidth: 3, dash: [8])).background(Theme.brand.opacity(0.06)).padding(8).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { model.dropTargeted }, set: { model.dropTargeted = $0 })) { providers in
            let group = DispatchGroup(); let lock = NSLock(); var urls: [URL] = []
            for p in providers { group.enter(); _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { lock.lock(); urls.append(u); lock.unlock() }; group.leave() } }
            group.notify(queue: .main) { model.receiveDrop(urls, device) }
            return true
        }
        .onAppear { model.open(device) }
    }

    var places: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AndroidModel.places, id: \.1) { p in
                    Button { model.open(device, path: p.1) } label: { Label(p.0, systemImage: p.2).font(.callout) }
                        .buttonStyle(.bordered).controlSize(.small).tint(model.path == p.1 ? Theme.brand : nil)
                }
            }
        }
    }

    var navBar: some View {
        HStack(spacing: 6) {
            Button { model.goBack(device) } label: { Image(systemName: "chevron.left") }.disabled(model.back.isEmpty || model.busy).help("Back")
            Button { model.goForward(device) } label: { Image(systemName: "chevron.right") }.disabled(model.forward.isEmpty || model.busy).help("Forward")
            Button { model.goUp(device) } label: { Image(systemName: "chevron.up") }.disabled(model.path == "/sdcard" || model.busy).help("Up one folder")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(model.crumbs.enumerated()), id: \.offset) { i, c in
                        if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                        Button(c.name) { model.open(device, path: c.path) }.buttonStyle(.link).fontWeight(c.path == model.path ? .bold : .regular)
                    }
                }
            }
            Spacer(minLength: 8)
            TextField("Filter", text: $model.filter).textFieldStyle(.roundedBorder).frame(width: 150)
            if model.busy { ProgressView().controlSize(.small) }
            Button { model.open(device, recordHistory: false) } label: { Image(systemName: "arrow.clockwise") }.disabled(model.busy).help("Refresh")
        }
    }

    /// Drag source for one phone item: the file is pulled over ADB when the drop happens (folders arrive as folders).
    func provider(for e: AndroidEntry) -> NSItemProvider {
        let serial = device.id, path = e.path, name = e.name
        // Small files are fetched when the drag starts and offered as a real file URL: every drop target (Finder, Mail, editors) understands that.
        if !e.isDirectory, e.size <= 64 << 20 {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pier-drag-" + UUID().uuidString)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if AndroidADB.pull(AndroidDevice(id: serial, state: .device, model: "", transport: "usb"), remote: path, to: dir.path) == nil, let p = NSItemProvider(contentsOf: dir.appendingPathComponent(name)) { return p }
        }
        let p = NSItemProvider(); p.suggestedName = e.name
        p.registerFileRepresentation(forTypeIdentifier: e.isDirectory ? UTType.folder.identifier : UTType.data.identifier, fileOptions: [], visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 1)
            DispatchQueue.global().async {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pier-drag-" + UUID().uuidString)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let err = AndroidADB.pull(AndroidDevice(id: serial, state: .device, model: "", transport: "usb"), remote: path, to: dir.path) {
                    completion(nil, false, NSError(domain: "Pier", code: 1, userInfo: [NSLocalizedDescriptionKey: err]))
                } else { progress.completedUnitCount = 1; completion(dir.appendingPathComponent(name), false, nil) }
            }
            return progress
        }
        return p
    }

    var fileTable: some View {
        Table(selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Name", value: \.name) { e in
                HStack(spacing: 6) { Image(systemName: e.isDirectory ? "folder.fill" : "doc").foregroundStyle(e.isDirectory ? Theme.brand : .secondary); Text(e.name).lineLimit(1) }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onDrag { provider(for: e) }
            }
            TableColumn("Size", value: \.size) { e in Text(e.isDirectory ? "--" : ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)).foregroundStyle(.secondary) }.width(min: 70, ideal: 90, max: 120)
            TableColumn("Modified", value: \.modified) { e in Text(e.modified).foregroundStyle(.secondary) }.width(min: 120, ideal: 140, max: 170)
        } rows: {
            ForEach(model.visible) { e in TableRow(e) }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let items = model.entries.filter { ids.contains($0.id) }
            if items.count == 1, let f = items.first, f.isDirectory { Button("Open") { model.open(device, path: f.path) } }
            if !items.isEmpty { Button("Download...") { model.selection = ids; model.downloadSelected(device) }; Divider(); Button("Delete...", role: .destructive) { model.selection = ids; model.deleteSelected(device) } }
        } primaryAction: { ids in
            if let e = model.entries.first(where: { ids.contains($0.id) }), e.isDirectory { model.open(device, path: e.path) }
        }
        .frame(minHeight: 280)
    }

    var actionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(model.selection.isEmpty ? "\(model.visible.count) items" : "\(model.selection.count) selected").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button { model.downloadSelected(device) } label: { Label("Download", systemImage: "arrow.down.to.line") }.disabled(model.selection.isEmpty || model.busy)
                Button(role: .destructive) { model.deleteSelected(device) } label: { Label("Delete", systemImage: "trash") }.disabled(model.selection.isEmpty || model.busy)
                Divider().frame(height: 18)
                Button { model.upload(device) } label: { Label("Send", systemImage: "square.and.arrow.up") }.disabled(model.busy).help("Send files or folders to this folder on the phone")
                Button { model.importPhotos(device, remote: "/sdcard/DCIM/Camera", title: "Choose where to import camera photos (already imported ones are skipped, identical duplicates are dropped)") } label: { Label("Import photos", systemImage: "photo.on.rectangle") }.disabled(model.busy).help("Copy new camera photos to the Mac, skipping ones already imported and identical duplicates")
                Button { model.importPhotos(device, remote: model.path, title: "Choose where to back up this folder") } label: { Label("Back up", systemImage: "externaldrive.badge.timemachine") }.disabled(model.busy).help("Copy new files of the current folder to the Mac")
            }
            Text("Tip: drag files from this list to a Finder window, or drop files from Finder here to send them to \(model.path).").font(.caption).foregroundStyle(.tertiary)
            if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct StorageBar: View {
    let st: AndroidStorage
    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            ProgressView(value: Double(st.usedBytes), total: Double(max(st.totalBytes, 1))).tint(Theme.brand)
            Text("\(ByteCountFormatter.string(fromByteCount: st.usedBytes, countStyle: .file)) used of \(ByteCountFormatter.string(fromByteCount: st.totalBytes, countStyle: .file))").font(.caption).foregroundStyle(.secondary)
        }
    }
}
