import SwiftUI
import PierCore

struct MenuBarView: View {
    @ObservedObject var model: DiagModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pier").font(.headline)
            if model.diagnoses.isEmpty { Text("No USB storage device").foregroundStyle(.secondary) }
            ForEach(model.diagnoses) { dx in
                HStack(spacing: 8) {
                    Image(systemName: dx.verdict.code.severity.symbol).foregroundStyle(dx.verdict.code.severity.color)
                    VStack(alignment: .leading) { Text(dx.device.name).bold(); Text(dx.verdict.headline).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Divider()
            Button("Open Pier") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            Button("Settings...") { openSettings(); NSApp.activate(ignoringOtherApps: true) }
            Button("Quit Pier") { NSApp.terminate(nil) }
        }.padding(12).frame(minWidth: 260)
    }
}
