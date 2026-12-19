import SwiftUI
import AppKit
import PierCore

@MainActor final class DiagModel: ObservableObject {
    @Published var diagnoses: [Diagnosis] = []
    @Published var selection: String?
    @Published var busy = false
    @Published var note = ""
    @Published var helperState: HelperState = HelperClient.shared.state
    @Published var helperReachable = true
    @Published var familiarity: [String: DeviceHistory.Familiarity] = [:]
    private var sightedKeys = Set<String>()
    private var loggedVerdicts: [String: VerdictCode] = [:]

    func setTrusted(_ dx: Diagnosis, _ on: Bool) { DeviceHistory.shared.setTrusted(dx.device, on); familiarity[dx.id] = on ? .trusted : .seen }
    private func record(_ list: [Diagnosis]) {
        for dx in list {
            let k = DeviceHistory.key(dx.device)
            if !sightedKeys.contains(k) { sightedKeys.insert(k); familiarity[dx.id] = DeviceHistory.shared.recordSighting(dx.device) }
            if loggedVerdicts[dx.id] != dx.verdict.code {
                loggedVerdicts[dx.id] = dx.verdict.code
                if dx.verdict.code == .blockedByPolicy || dx.verdict.code == .likelyBlockedByPolicy || dx.verdict.code == .deviceFaulty || !dx.device.behaviourWarnings.isEmpty {
                    DeviceHistory.shared.log(.init(time: Date(), kind: dx.verdict.code.rawValue, device: dx.device.name, detail: String(format: "%04x:%04x", dx.device.vendorID, dx.device.productID)))
                }
            }
        }
    }
    private var timer: Timer?

    func enableHelper() {
        do { try HelperClient.shared.register() } catch { note = "Could not register the helper: \(error.localizedDescription)" }
        helperState = HelperClient.shared.state
    }

    func mount(_ dx: Diagnosis, partition: String, kind: FSKind) {
        busy = true; note = "Mounting \(partition)..."
        Task {
            if UserDefaults.standard.bool(forKey: "vmMode"), let whole = SafeEject.wholeDisk(of: partition) {   // VM mode: inspect first
                note = "VM mode: copying \(dx.device.name) read-only and scanning it in the mini-VM..."
                switch await VMRead.read(wholeDisk: whole, deviceName: dx.device.name) {
                case .failure(let e): busy = false; note = "VM mode could not scan the drive, so it was not mounted: \(e.localizedDescription)"; return
                case .success(let rep):
                    let clean = rep.malware == 0 && rep.autorun == 0 && rep.doubleExtension == 0
                    if !clean {
                        let a = NSAlert(); a.messageText = "The mini-VM found something suspicious"; a.informativeText = rep.text + "\n\nMount the drive anyway?"
                        a.addButton(withTitle: "Do not mount"); a.addButton(withTitle: "Mount anyway")
                        if a.runModal() != .alertSecondButtonReturn { busy = false; note = "Not mounted: " + rep.verdict; return }
                    } else { note = "VM mode: " + rep.verdict + " Mounting..." }
                }
            }
            let r = await HelperClient.shared.mount(source: partition, fs: kind, volumeName: dx.device.name, readOnly: false)
            busy = false
            switch r {
            case .success(let m): note = "Mounted at \(m.mountPoint) (\(m.readOnly ? "read-only" : "read-write")). " + m.notes.joined(separator: " ")
            case .failure(let e): note = e.localizedDescription
            }
            refresh()
        }
    }

    private var cachedPolicy: PolicyEvidence?
    private var cachedPolicyAt = Date.distantPast

    /// Sample devices for screenshots and UI work: `Pier --demo`.
    func loadDemo() {
        func dev(_ name: String, _ vendor: String, vid: Int, pid: Int, hubs: [String], media: [String], mounts: [String]) -> USBStorageDevice {
            USBStorageDevice(name: name, vendorName: vendor, vendorID: vid, productID: pid, locationID: pid, speed: "5 Gb/s", requestedPowerMA: 896, behindHubs: hubs, interfaceClass: 8, interfaceProtocol: 0x50,
                             driverClasses: ["IOUSBMassStorageDriver", "IOSCSILogicalUnitNub", "IOBlockStorageDriver"], bsdNames: media, mountPoints: mounts)
        }
        let none = PolicyEvidence(managedByMDM: false, items: [])
        let blocked = PolicyEvidence(managedByMDM: true, items: [PolicyItem(source: "system log", finding: "Security software logged 2 \"device blocked\" events (devices: Backup Disk).", effect: .blocksStorage, verified: true)], blockedBSDNames: ["disk6s1"], recentBlockEvents: 2)
        let faultyProbe = DeepProbeResult(attempted: true, errorCode: 0, errorText: "", ready: false, inquiry: "Generic Flash", capacityBytes: 0, blockSize: 0, senseKey: 3, asc: 0x11, ascq: 0, mbrSignatureOK: false, firstPartitionType: 0, gptPresent: false, writeProtected: nil)
        diagnoses = [
            Diagnoser.diagnose(dev("Travel Stick", "SanDisk", vid: 0x0781, pid: 0x5572, hubs: [], media: ["disk5", "disk5s1"], mounts: ["/Volumes/TRAVEL"]), policy: none),
            Diagnoser.diagnose(dev("Backup Disk", "Western Digital", vid: 0x1058, pid: 0x10b8, hubs: ["USB3.1 Hub"], media: ["disk6", "disk6s1"], mounts: []), policy: blocked),
            Diagnoser.diagnose(dev("Old Stick", "Generic", vid: 0x090c, pid: 0x1000, hubs: [], media: [], mounts: []), policy: none, deep: faultyProbe),
        ]
        selection = CommandLine.arguments.contains("--demo-first") ? diagnoses[0].id : diagnoses[1].id
    }

    func checkHelper() {
        helperState = HelperClient.shared.state
        guard helperState == .enabled else { helperReachable = true; return }
        Task {
            var ok = await HelperClient.shared.reachable()
            if !ok {   // after an upgrade the installer removes the launchd job; registering again recreates it (no new approval is needed with a stable signature)
                try? HelperClient.shared.register()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                ok = await HelperClient.shared.reachable()
            }
            helperReachable = ok
        }
    }

    func repairHelper() {
        do { try HelperClient.shared.repair() } catch { note = "Could not repair the helper: \(error.localizedDescription)" }
        helperState = HelperClient.shared.state; checkHelper()
    }

    func start() {
        checkHelper()
        if CommandLine.arguments.contains("--demo") { loadDemo(); return }
        refresh()
        timer?.invalidate()
        let every = max(2, UserDefaults.standard.double(forKey: "refreshSeconds") == 0 ? 4 : UserDefaults.standard.double(forKey: "refreshSeconds"))
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }

    func refresh(force: Bool = false) {
        guard !busy else { return }
        let deepByID = Dictionary(uniqueKeysWithValues: diagnoses.compactMap { d in d.deep.map { (d.id, $0) } })
        let useLog = UserDefaults.standard.object(forKey: "checkSystemLog") as? Bool ?? true
        let cached = (!force && Date().timeIntervalSince(cachedPolicyAt) < 30) ? cachedPolicy : nil
        Task.detached {
            let devices = USBScanner.scan()
            // The system-log check is slow: only run it when some device is not mounted, and cache it for 30 seconds.
            let needsPolicy = devices.contains { !$0.isMounted }
            let policy = cached ?? PolicyInspector.inspect(checkLog: useLog && needsPolicy)
            let result = devices.map { Diagnoser.diagnose($0, policy: policy, deep: deepByID["\($0.vendorID):\($0.productID):\($0.locationID)"]) }
            await MainActor.run {
                self.cachedPolicy = policy; if cached == nil { self.cachedPolicyAt = Date() }
                self.diagnoses = result; self.record(result)
                if !(self.selection ?? "").hasPrefix("android:"), !(self.selection ?? "").hasPrefix("image:"), self.selection != "bluetooth", self.selection == nil || !result.contains(where: { $0.id == self.selection }) { self.selection = result.first?.id }
            }
        }
    }

    /// Deep check through the macOS administrator password dialog (osascript). Read-only SCSI queries only.
    func deepCheck(_ dx: Diagnosis) {
        if HelperClient.shared.state == .enabled {
            busy = true; note = ""
            let id = dx.id, vid = dx.device.vendorID, pid = dx.device.productID
            Task {
                let r = await HelperClient.shared.deepProbe(vid: vid, pid: pid)
                busy = false
                if let r, let i = diagnoses.firstIndex(where: { $0.id == id }) { diagnoses[i] = Diagnoser.diagnose(diagnoses[i].device, policy: diagnoses[i].policy, deep: r) }
                else { note = "The helper did not answer; falling back to the password dialog."; legacyDeepCheck(dx) }
            }
            return
        }
        legacyDeepCheck(dx)
    }

    func legacyDeepCheck(_ dx: Diagnosis) {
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

