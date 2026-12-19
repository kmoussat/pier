import SwiftUI
import AppKit
import ServiceManagement
import PierCore

@main struct PierApp: App {
    @StateObject private var model = DiagModel()
    @StateObject private var android = AndroidModel()
    @AppStorage("showMenuBarIcon") private var showMenuBar = true
    @AppStorage("developerMode") private var developerMode = false

    init() {
        // Headless helpers for testing: Pier --helper-status | --register-helper | --unregister-helper
        let a = CommandLine.arguments
        if a.contains("--helper-status") { print("helper: \(HelperClient.shared.state.rawValue)"); exit(0) }
        if a.contains("--register-helper") {
            do { try HelperClient.shared.register(); print("register ok, state: \(HelperClient.shared.state.rawValue)") } catch { print("register failed: \(error)") }
            exit(0)
        }
        if a.contains("--helper-ping") || a.contains("--helper-deep") || a.contains("--helper-mount") {
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                let h = HelperClient.shared
                print("ping:", await h.ping() ?? "no answer")
                if let i = a.firstIndex(of: "--helper-deep"), i + 2 < a.count, let v = Int(a[i + 1]), let p = Int(a[i + 2]) {
                    if let r = await h.deepProbe(vid: v, pid: p) { print("deep: worked=\(r.worked) healthy=\(r.healthy) \(r.inquiry) \(r.capacityBytes) bytes err=\(r.errorText)") } else { print("deep: refused or no answer") }
                }
                if let i = a.firstIndex(of: "--helper-mount"), i + 2 < a.count, let k = FSKind(rawValue: a[i + 2]) {
                    switch await h.mount(source: a[i + 1], fs: k, volumeName: "PierTest", readOnly: true) {
                    case .success(let m): print("mount ok:", m.mountPoint, m.readOnly, m.notes)
                    case .failure(let e): print("mount refused/failed:", e.localizedDescription)
                    }
                }
                done.signal()
            }
            done.wait(); exit(0)
        }
        if a.contains("--unregister-helper") { do { try HelperClient.shared.unregister(); print("unregistered") } catch { print("unregister failed: \(error)") }; exit(0) }
    }

    var body: some Scene {
        WindowGroup("Pier", id: "main") { ContentView(model: model, android: android) }
            .commands { AboutCommand() }
        Window("About Pier", id: "about") { AboutView() }.windowResizability(.contentSize)
        Settings { SettingsView(model: model) }
        MenuBarExtra(isInserted: $showMenuBar) { MenuBarView(model: model) } label: { HStack(spacing: 2) { Image(nsImage: MenuBarGlyph.image); if developerMode { Text("DEV").font(.system(size: 9, weight: .heavy)) } } }
            .menuBarExtraStyle(.window)
    }
}

struct AboutCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) { Button("About Pier") { openWindow(id: "about") } }
    }
}
