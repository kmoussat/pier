import SwiftUI
import PierCore

/// Navigation state of the mini-VM file explorer.
@MainActor final class VMExplorerNav: ObservableObject {
    @Published var folder = ""            // "" = drive root, otherwise "a/b"
    @Published var filter = ""
    @Published var onlyFlagged = false
    @Published var selected: Set<String> = []
    @Published var message = ""
    @Published var copying = false

    struct Row: Identifiable { var id: String; var name: String; var isFolder: Bool; var size: Int64; var count: Int; var flags: [VMEntry.Flag] }

    func rows(_ entries: [VMEntry]) -> [Row] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var files: [Row] = []; var dirs: [String: (size: Int64, count: Int, flags: Set<VMEntry.Flag>)] = [:]
        let f = filter.lowercased()
        for e in entries where e.path.hasPrefix(prefix) {
            if onlyFlagged && e.flags.isEmpty { continue }
            if !f.isEmpty && !e.path.lowercased().contains(f) { continue }
            let rest = String(e.path.dropFirst(prefix.count))
            if let slash = rest.firstIndex(of: "/") {
                let d = String(rest[..<slash]); var cur = dirs[d] ?? (0, 0, [])
                cur.size += e.size; cur.count += 1; cur.flags.formUnion(e.flags); dirs[d] = cur
            } else { files.append(Row(id: e.path, name: rest, isFolder: false, size: e.size, count: 1, flags: e.flags)) }
        }
        let folders = dirs.map { Row(id: prefix + $0.key, name: $0.key, isFolder: true, size: $0.value.size, count: $0.value.count, flags: Array($0.value.flags)) }.sorted { $0.name.lowercased() < $1.name.lowercased() }
        return folders + files.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    var crumbs: [(String, String)] {
        var out: [(String, String)] = [("Drive", "")]; var acc = ""
        for part in folder.split(separator: "/") { acc += (acc.isEmpty ? "" : "/") + part; out.append((String(part), acc)) }
        return out
    }
    func up() { folder = (folder as NSString).deletingLastPathComponent }
}

/// Read-only explorer for the files the mini-VM found on a drive or image. Nothing here touches the real drive: it only shows the listing the guest produced.
struct VMExplorerView: View {
    let report: VMReadReport
    var imagePath: String? = nil      // raw image the VM can read again to extract files; nil disables copy-out
    @StateObject private var nav = VMExplorerNav()

    private func color(_ f: VMEntry.Flag) -> Color { switch f { case .malware: .red; case .autorun, .disguised: .orange; case .program, .script: .yellow; case .archive: .gray } }

    var body: some View {
        let rows = nav.rows(report.entries)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { nav.up() } label: { Image(systemName: "chevron.up") }.disabled(nav.folder.isEmpty).help("Up one folder")
                ForEach(Array(nav.crumbs.enumerated()), id: \.offset) { i, c in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                    Button(c.0) { nav.folder = c.1 }.buttonStyle(.link).fontWeight(i == nav.crumbs.count - 1 ? .bold : .regular)
                }
                Spacer()
                Toggle("Only flagged", isOn: $nav.onlyFlagged).toggleStyle(.checkbox).font(.caption)
                TextField("Filter", text: $nav.filter).textFieldStyle(.roundedBorder).frame(width: 150)
            }
            if report.entries.isEmpty {
                Text(report.files == 0 ? "No files were found on this drive." : "This scan did not include a file listing (the Docker engine does not return one; the embedded VM does).").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { r in
                            HStack(spacing: 8) {
                                Image(systemName: r.isFolder ? "folder.fill" : "doc").foregroundStyle(r.isFolder ? Theme.brand : .secondary).frame(width: 20)
                                Text(r.name).lineLimit(1).fontWeight(r.flags.isEmpty ? .regular : .semibold)
                                ForEach(Array(Set(r.flags)).sorted { $0.rawValue < $1.rawValue }, id: \.self) { f in
                                    Text(f.rawValue).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(color(f).opacity(0.25))).foregroundStyle(color(f))
                                }
                                Spacer()
                                Text(r.isFolder ? "\(r.count) file\(r.count == 1 ? "" : "s")  \(ByteCountFormatter.string(fromByteCount: r.size, countStyle: .file))" : ByteCountFormatter.string(fromByteCount: r.size, countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4).padding(.horizontal, 6)
                            .background(nav.selected.contains(r.id) ? Color.accentColor.opacity(0.25) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { if r.isFolder { nav.folder = r.id; nav.selected = [] } }
                            .simultaneousGesture(TapGesture().onEnded {
                                if NSEvent.modifierFlags.contains(.command) { if nav.selected.contains(r.id) { nav.selected.remove(r.id) } else { nav.selected.insert(r.id) } } else { nav.selected = [r.id] }
                            })
                            Divider()
                        }
                        if rows.isEmpty { Text("Nothing matches.").foregroundStyle(.secondary).padding(8) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.08)))
                HStack {
                    Button { nav.selected = Set(rows.map { $0.id }) } label: { Text("Select all here") }.font(.caption)
                    Button { copyOut() } label: { Label("Copy out selected (\(nav.selected.count))...", systemImage: "square.and.arrow.up") }
                        .disabled(nav.selected.isEmpty || imagePath == nil || nav.copying).help(imagePath == nil ? "Copy-out needs the drive image, which is no longer available. Run the scan again." : "Copy the selected files out of the VM into a folder on this Mac")
                    if nav.copying { ProgressView().controlSize(.small) }
                    if !nav.message.isEmpty { Text(nav.message).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Text("\(report.entries.count) file(s) listed\(report.truncated ? " (list capped; more files exist)" : ""). Read-only view of what the mini-VM extracted; nothing has been opened or run. Flags come from file names and signature matches.").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}


extension VMExplorerView {
    /// Expands the selection to files, warns about flagged ones (malware-flagged files are never copied), asks for a destination and copies through the VM.
    @MainActor func copyOut() {
        guard let image = imagePath else { return }
        var picked: [VMEntry] = []
        for sel in nav.selected {
            if let e = report.entries.first(where: { $0.path == sel }) { picked.append(e) }
            else { picked += report.entries.filter { $0.path.hasPrefix(sel + "/") } }   // a folder row
        }
        picked = Array(Set(picked)).sorted { $0.path < $1.path }
        let malware = picked.filter { $0.flags.contains(.malware) }
        picked.removeAll { $0.flags.contains(.malware) }
        let risky = picked.filter { !$0.flags.isEmpty }
        guard !picked.isEmpty else { nav.message = malware.isEmpty ? "Nothing selected." : "The selected files matched malware signatures and are never copied out."; return }
        if !risky.isEmpty {
            let a = NSAlert(); a.messageText = "Some selected files are flagged"
            a.informativeText = "\(risky.count) file(s) look suspicious (autorun, disguised names, programs or scripts):\n" + risky.prefix(6).map { "- " + $0.path }.joined(separator: "\n") + (malware.isEmpty ? "" : "\n\n\(malware.count) file(s) matching malware signatures are excluded.") + "\n\nCopied files are marked as downloaded from the internet, and Pier never opens them. Copy anyway?"
            a.addButton(withTitle: "Do not copy"); a.addButton(withTitle: "Copy anyway")
            if a.runModal() != .alertSecondButtonReturn { return }
        }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true; panel.prompt = "Copy here"
        panel.message = "Choose the folder that will receive \(picked.count) file(s) (folders are kept, existing files are never overwritten)"
        var chosen: URL?
        if let i = CommandLine.arguments.firstIndex(of: "--copyout-dest"), i + 1 < CommandLine.arguments.count { chosen = URL(fileURLWithPath: CommandLine.arguments[i + 1]) }   // test hook: skips the folder panel
        else if panel.runModal() == .OK { chosen = panel.url }
        guard let dest = chosen else { return }
        let total = picked.reduce(Int64(0)) { $0 + $1.size }, paths = picked.map { $0.path }, nav = self.nav
        nav.copying = true; nav.message = "Copying \(picked.count) file(s) through the mini-VM..."
        Task.detached {
            let r = VMRead.copyOut(image: image, paths: paths, destination: dest, expectedBytes: total)
            await MainActor.run {
                nav.copying = false
                switch r {
                case .success(let c): nav.message = "Copied \(c.written.count) file(s) (\(ByteCountFormatter.string(fromByteCount: c.bytes, countStyle: .file)))" + (c.skipped.isEmpty ? "." : "; skipped \(c.skipped.count): " + c.skipped.prefix(2).joined(separator: ", ")) + (malware.isEmpty ? "" : "; \(malware.count) malware-flagged excluded.")
                case .failure(let e): nav.message = e.localizedDescription
                }
            }
        }
    }
}
