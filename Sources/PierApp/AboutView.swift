import SwiftUI
import AppKit

struct AboutView: View {
    private var version: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev" }
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Pier").font(.largeTitle.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            if UserDefaults.standard.bool(forKey: "developerMode") { Label("Developer mode is on", systemImage: "hammer.fill").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.orange)).foregroundStyle(.black) }
            Text("Every drive, both ways.").italic()
            Divider().padding(.horizontal, 40)
            VStack(alignment: .leading, spacing: 4) {
                Text("Open source, GPL-3.0-or-later").bold()
                Link("github.com/kmoussat/pier", destination: URL(string: "https://github.com/kmoussat/pier")!)
                Text("Built with: ntfs-3g (GPL/LGPL), e2fsprogs (GPL), libusb (LGPL), FUSE-T.").font(.caption).foregroundStyle(.secondary)
                Text("Pier does not bypass security policies.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(28).frame(width: 420)
    }
}
