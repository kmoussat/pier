import SwiftUI
import AppKit
import PierCore

@MainActor final class DiagModel: ObservableObject {
    @Published var diagnoses: [Diagnosis] = []
    @Published var selection: String?
    @Published var busy = false
    @Published var note = ""
    private var timer: Timer?

    func start() { refresh(); timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } } }

    func refresh() {
        guard !busy else { return }
        let deepByID = Dictionary(uniqueKeysWithValues: diagnoses.compactMap { d in d.deep.map { (d.id, $0) } })
        Task.detached {
            let policy = PolicyInspector.inspect()
            let result = USBScanner.scan().map { Diagnoser.diagnose($0, policy: policy, deep: deepByID["\($0.vendorID):\($0.productID):\($0.locationID)"]) }
            await MainActor.run { self.diagnoses = result; if self.selection == nil || !result.contains(where: { $0.id == self.selection }) { self.selection = result.first?.id } }
        }
    }

    /// Deep check through the macOS administrator password dialog (osascript). Read-only SCSI queries only.
    func deepCheck(_ dx: Diagnosis) {
        guard let helper = Bundle.main.url(forResource: "pier", withExtension: nil, subdirectory: "Helpers")?.path ?? Optional(Bundle.main.bundlePath + "/Contents/Helpers/pier"),
              FileManager.default.isExecutableFile(atPath: helper) else { note = "Helper not found in the app bundle."; return }
        busy = true; note = "Waiting for administrator approval..."
        let id = dx.id, vid = dx.device.vendorID, pid = dx.device.productID
        Task.detached {
            let script = "do shell script \"'\(helper)' deep \(vid) \(pid)\" with administrator privileges"
            var err: NSDictionary?
            let out = NSAppleScript(source: script)?.executeAndReturnError(&err)
            let errMessage: String? = err.map { ($0[NSAppleScript.errorMessage] as? String) ?? "Cancelled." }
            let outString = out?.stringValue
            await MainActor.run {
                self.busy = false
                if let errMessage { self.note = errMessage; return }
                if let s = outString, let data = s.data(using: .utf8), let r = try? JSONDecoder().decode(DeepProbeResult.self, from: data) {
                    if let i = self.diagnoses.firstIndex(where: { $0.id == id }) {
                        let policy = self.diagnoses[i].policy
                        self.diagnoses[i] = Diagnoser.diagnose(self.diagnoses[i].device, policy: policy, deep: r)
                    }
                    self.note = ""
                } else { self.note = "The deep check returned no result." }
            }
        }
    }
}

struct StatusDot: View {
    let s: LayerStatus
    var color: Color { switch s { case .ok: .green; case .warning: .orange; case .failed: .red; default: .gray } }
    var body: some View { Circle().fill(color).frame(width: 10, height: 10).accessibilityLabel(s.rawValue) }
}

struct DetailView: View {
    let dx: Diagnosis
    @ObservedObject var model: DiagModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(dx.verdict.headline).font(.title2.bold())
                Text(dx.verdict.explanation).fixedSize(horizontal: false, vertical: true)
                if !dx.verdict.actions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) { ForEach(dx.verdict.actions, id: \.self) { Label($0, systemImage: "arrow.right.circle") } }
                }
                HStack {
                    Button("Run deep check") { model.deepCheck(dx) }.disabled(model.busy || dx.deep != nil)
                    Button("Copy diagnostics") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Report.text(dx), forType: .string) }
                    if model.busy { ProgressView().controlSize(.small) }
                }
                if !model.note.isEmpty { Text(model.note).foregroundStyle(.secondary) }
                Divider()
                Text("Checks").font(.headline)
                ForEach(dx.layers) { l in
                    HStack(alignment: .top) { StatusDot(s: l.status); VStack(alignment: .leading) { Text(l.title).bold(); Text(l.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
                }
            }.padding()
        }
    }
}

struct ContentView: View {
    @StateObject var model = DiagModel()
    var body: some View {
        NavigationSplitView {
            List(model.diagnoses, selection: $model.selection) { dx in
                VStack(alignment: .leading) { Text(dx.device.name).bold(); Text(dx.verdict.headline).font(.caption).foregroundStyle(.secondary) }.tag(dx.id)
            }.navigationSplitViewColumnWidth(min: 200, ideal: 240)
             .overlay { if model.diagnoses.isEmpty { Text("No USB storage device found.\nPlug one in.").multilineTextAlignment(.center).foregroundStyle(.secondary) } }
        } detail: {
            if let dx = model.diagnoses.first(where: { $0.id == model.selection }) { DetailView(dx: dx, model: model) } else { Text("Select a device").foregroundStyle(.secondary) }
        }
        .frame(minWidth: 720, minHeight: 460)
        .onAppear { model.start() }
    }
}

@main struct PierApp: App {
    var body: some Scene { WindowGroup("Pier") { ContentView() } }
}
