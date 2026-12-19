import SwiftUI
import ServiceManagement
import PierCore

struct SettingsView: View {
    @ObservedObject var model: DiagModel
    @AppStorage("showMenuBarIcon") private var showMenuBar = true
    @AppStorage("checkSystemLog") private var checkSystemLog = true
    @AppStorage("refreshSeconds") private var refreshSeconds = 4.0
    @AppStorage("mountReadOnlyByDefault") private var readOnlyDefault = false
    @AppStorage("hideAppleDouble") private var hideAppleDouble = true
    @AppStorage("vmMode") private var vmMode = false
    @AppStorage("developerMode") private var developerMode = false
    @StateObject private var login = LoginState()

    var body: some View {
        TabView {
            Form {
                Toggle("Launch Pier at login", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                Toggle("Show Pier in the menu bar", isOn: $showMenuBar)
                Picker("Check devices every", selection: $refreshSeconds) { Text("2 seconds").tag(2.0); Text("4 seconds").tag(4.0); Text("10 seconds").tag(10.0) }
                Text("Language follows the system language. English and French are available so far.").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Toggle("Mount non-native filesystems read-only by default", isOn: $readOnlyDefault)
                Toggle("Hide macOS metadata files (._ and .DS_Store) on foreign filesystems", isOn: $hideAppleDouble)
                Text("Dirty, hibernated or unrecovered volumes are always mounted read-only, whatever these settings say.").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).tabItem { Label("Devices", systemImage: "externaldrive") }

            Form {
                Toggle("VM mode: scan a drive in the mini-VM before mounting it", isOn: $vmMode)
                Text("The drive is copied read-only into a temporary image and inspected inside an isolated Linux VM (no network, nothing mounted on this Mac). Pier mounts it only if nothing suspicious is found, or after you confirm. Needs the helper. Takes about as long as reading the whole drive.").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).tabItem { Label("Safety", systemImage: "shield.lefthalf.filled") }

            DeveloperSettingsTab()
                .tabItem { Label("Developer", systemImage: "hammer") }



            Form {
                LabeledContent("Helper status", value: model.helperState.rawValue)
                HStack {
                    Button("Enable helper") { model.enableHelper() }.disabled(model.helperState == .enabled)
                    Button("Repair helper") { model.repairHelper() }.disabled(model.helperState != .enabled)
                    Button("Disable helper") { try? HelperClient.shared.unregister(); model.helperState = HelperClient.shared.state }.disabled(model.helperState != .enabled)
                }
                LabeledContent("FUSE-T", value: MountEngine.fuseInstalled() ? "installed" : "not installed")
                Text("The helper performs the few actions that need administrator rights (deep device check, mounting). It only touches external USB disks and refuses anything a policy blocks. Approve it in System Settings > General > Login Items & Extensions.").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).tabItem { Label("Helper", systemImage: "lock.shield") }

            Form {
                Toggle("Read the system log to detect devices blocked by security software", isOn: $checkSystemLog)
                Text("Pier sends nothing anywhere. Diagnostics stay on this Mac unless you press Copy diagnostics. Serial numbers are never included.").font(.caption).foregroundStyle(.secondary)
                Text("Pier never tries to get around a policy: devices that a policy blocks are not mounted, not attached to virtual machines and not read.").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).tabItem { Label("Privacy", systemImage: "hand.raised") }
        }.frame(width: 540, height: 420)
    }
}

/// Developer mode: a deliberate switch with a plain explanation. It only adds test-image features; it never changes how real devices are gated.
@MainActor final class DeveloperConfirm: ObservableObject { @Published var confirming = false }

struct DeveloperSettingsTab: View {
    @AppStorage("developerMode") private var developerMode = false
    @StateObject private var conf = DeveloperConfirm()
    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { developerMode }, set: { on in if on { conf.confirming = true } else { developerMode = false } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Developer Mode").font(.headline)
                        Text(developerMode ? "On: the window and menu bar show DEVELOPER MODE" : "Off").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("What it does") {
                Text("Adds a Test images section: open a raw disk image (for example a copy of a USB stick) and use the same tools on it: read it through the mini-VM, copy files out, mount read/write with FUSE-T.")
                Text("Use it to test Pier itself, or to work on images you already have.")
            }
            Section("Where the mini-VM works") {
                Text("Disk images you open: read them through the mini-VM, copy files out, mount read/write with FUSE-T.")
                Text("USB drives that macOS shows as a disk and that no policy blocks: the same mini-VM button works on the device page.")
                Text("Devices a policy blocks, or devices with no disk: the mini-VM is off. Pier never passes a USB device into a virtual machine.")
            }
            Section("What it does not do") {
                Text("It does not change how real devices are handled. A device that a policy on this Mac blocks stays blocked: Pier does not read it, mount it or pass it to a virtual machine.")
                Text("It does not turn off any safety check, and it never sends anything over the network.")
            }
            Section("Your responsibility") {
                Text("Developer Mode is for testing and learning. Use it on your own machines and on images you are allowed to handle. Do not use it to get around your organisation's device controls.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Turn on Developer Mode?", isPresented: $conf.confirming, titleVisibility: .visible) {
            Button("Turn on Developer Mode") { developerMode = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pier will show the DEVELOPER MODE bar and enable test-image features. Device blocks by policy are unchanged.")
        }
    }
}

final class LoginState: ObservableObject {
    @Published var enabled = SMAppService.mainApp.status == .enabled
    func set(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
        enabled = SMAppService.mainApp.status == .enabled
    }
}
