import SwiftUI
import AppKit
import PierCore

/// Developer mode: raw disk images stand in for devices so Pier itself can be tested on any Mac, including managed ones where real USB storage is blocked.
/// Images are plain files: nothing here touches a real device or any device-control policy.
@MainActor final class DevImageModel: ObservableObject {
    @Published var images: [String] = []
    @Published var output: [String: String] = [:]
    @Published var reports: [String: VMReadReport] = [:]
    @Published var busy = false
    @Published var mounts: [String: String] = [:]    // image path -> mount point

    func add() {
        let p = NSOpenPanel(); p.message = "Choose a raw disk image (.img, .dmg is not supported) to use as a test device"; p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls where !images.contains(u.path) { images.append(u.path) }
    }

    /// Filesystem by magic bytes (raw filesystem images without a partition table, like the ones Pier's test scripts create).
    static func kind(of path: String) -> (label: String, fs: FSKind?) {
        guard let h = FileHandle(forReadingAtPath: path) else { return ("unreadable", nil) }
        defer { try? h.close() }
        func read(_ off: UInt64, _ n: Int) -> Data { try? h.seek(toOffset: off); return (try? h.read(upToCount: n)) ?? Data() }
        if String(decoding: read(3, 8), as: UTF8.self) == "NTFS    " { return ("NTFS", .ntfs) }
        if read(1080, 2) == Data([0x53, 0xEF]) { return ("ext2/3/4", .ext) }
        if String(decoding: read(3, 8), as: UTF8.self) == "EXFAT   " { return ("exFAT", nil) }
        if String(decoding: read(82, 5), as: UTF8.self) == "FAT32" { return ("FAT32", nil) }
        return ("unknown or partitioned image", nil)
    }

    func scan(_ path: String) {
        busy = true; output[path] = "Reading the image in the mini-VM..."
        Task.detached {
            let r = VMRead.scan(image: path)
            await MainActor.run {
                self.busy = false
                switch r { case .success(let rep): self.output[path] = rep.text; self.reports[path] = rep; case .failure(let e): self.output[path] = e.localizedDescription }
            }
        }
    }

    func mount(_ path: String, fs: FSKind) {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let mp = NSHomeDirectory() + "/PierTest/" + name
        busy = true; output[path] = "Mounting with FUSE-T..."
        Task.detached {
            let text: String; var mountPoint: String?
            do { let m = try MountEngine.mount(MountRequest(source: path, fs: fs, mountPoint: mp, readOnly: false, volumeName: "PIERTEST")); text = "Mounted at \(m.mountPoint) (\(m.readOnly ? "read-only" : "read-write")). " + m.notes.joined(separator: " "); mountPoint = m.mountPoint }
            catch { text = error.localizedDescription }
            await MainActor.run { self.busy = false; self.output[path] = text; if let mountPoint { self.mounts[path] = mountPoint } }
        }
    }

    func unmount(_ path: String) {
        guard let mp = mounts[path] else { return }
        do { try MountEngine.unmount(mp); mounts[path] = nil; output[path] = "Unmounted." } catch { output[path] = error.localizedDescription }
    }
}

struct DevImageView: View {
    let path: String
    @ObservedObject var dev: DevImageModel
    var body: some View {
        let k = DevImageModel.kind(of: path)
        VStack(alignment: .leading, spacing: 14) {
            Text((path as NSString).lastPathComponent).font(.title.bold())
            Text("Test device (disk image). Filesystem: \(k.label). Developer mode: a stand-in for a real device; no real device or policy is involved.").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { dev.scan(path) } label: { Label("Read through mini-VM", systemImage: "shield.lefthalf.filled") }.buttonStyle(.borderedProminent).tint(Theme.brand).disabled(dev.busy)
                if let fs = k.fs {
                    if let mp = dev.mounts[path] {
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: mp)) } label: { Label("Open in Finder", systemImage: "folder") }
                        Button { dev.unmount(path) } label: { Label("Unmount", systemImage: "eject") }
                    } else {
                        Button { dev.mount(path, fs: fs) } label: { Label("Mount \(k.label) read/write (FUSE-T)", systemImage: "square.and.arrow.down.on.square") }.disabled(dev.busy || !MountEngine.fuseInstalled())
                    }
                }
                if dev.busy { ProgressView().controlSize(.small) }
            }
            if let o = dev.output[path] { ScrollView { Text(o).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: dev.reports[path] == nil ? .infinity : 130).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.12))) }
            if let r = dev.reports[path] { Text("Files in the mini-VM").font(.headline); VMExplorerView(report: r, imagePath: path).frame(minHeight: 230) }
            Spacer()
        }.padding(24)
    }
}
