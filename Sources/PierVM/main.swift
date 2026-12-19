// pier-vm: boots the embedded Linux guest with Apple's Virtualization framework and prints the guest's JSON scan report on stdout.
// usage: pier-vm KERNEL INITRD DISK_IMAGE [CLAMDB_IMAGE] [--timeout SECONDS]
// The guest has no network device and no shared folders; the disk (and signature disk) are attached read-only.
import Foundation
import Virtualization

var args = Array(CommandLine.arguments.dropFirst())
var timeout = 600.0
if let i = args.firstIndex(of: "--timeout"), i + 1 < args.count { timeout = Double(args[i + 1]) ?? 600; args.removeSubrange(i...(i + 1)) }
var requestPathVar: String?
if let i = args.firstIndex(of: "--request"), i + 1 < args.count { requestPathVar = args[i + 1]; args.removeSubrange(i...(i + 1)) }
let requestPath = requestPathVar
nonisolated(unsafe) var tempInitrd: String?
guard args.count >= 3 else { FileHandle.standardError.write(Data("usage: pier-vm KERNEL INITRD DISK_IMAGE [CLAMDB_IMAGE] [--timeout S]\n".utf8)); exit(2) }

let cfg = VZVirtualMachineConfiguration()
cfg.cpuCount = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)); cfg.memorySize = 3 << 30
let boot = VZLinuxBootLoader(kernelURL: URL(fileURLWithPath: args[0]))
var initrdPath = args[1]
if let rp = requestPath, let list = FileManager.default.contents(atPath: rp) {
    // Copy-out mode: append a tiny cpio archive (/request/list) to a temporary copy of the initramfs; the guest init sees it and extracts instead of scanning.
    func hex(_ v: Int) -> String { String(format: "%08X", v) }
    func entry(_ name: String, mode: Int, data: Data) -> Data {
        var d = Data(("070701" + hex(0) + hex(mode) + hex(0) + hex(0) + hex(1) + hex(0) + hex(data.count) + hex(0) + hex(0) + hex(0) + hex(0) + hex(name.utf8.count + 1) + hex(0)).utf8)
        d.append(Data(name.utf8)); d.append(0)
        while d.count % 4 != 0 { d.append(0) }
        d.append(data); while d.count % 4 != 0 { d.append(0) }
        return d
    }
    var extra = entry("request", mode: 0o040755, data: Data()); extra += entry("request/list", mode: 0o100644, data: list); extra += entry("TRAILER!!!", mode: 0, data: Data())
    let tmp = NSTemporaryDirectory() + "pier-initramfs-\(getpid())"
    if var base = FileManager.default.contents(atPath: args[1]) { while base.count % 4 != 0 { base.append(0) }; base.append(extra);   // the kernel only accepts a following archive at a 4-byte boundary
        FileManager.default.createFile(atPath: tmp, contents: base); initrdPath = tmp; tempInitrd = tmp }
}
boot.initialRamdiskURL = URL(fileURLWithPath: initrdPath); boot.commandLine = "console=hvc0 quiet loglevel=0"
cfg.bootLoader = boot
let out = Pipe(), inp = Pipe()
let port = VZVirtioConsoleDeviceSerialPortConfiguration()
port.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: inp.fileHandleForReading, fileHandleForWriting: out.fileHandleForWriting)
cfg.serialPorts = [port]
cfg.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
do {
    var disks: [VZStorageDeviceConfiguration] = []
    for path in Array(args[2..<min(4, args.count)]) {
        disks.append(VZVirtioBlockDeviceConfiguration(attachment: try VZDiskImageStorageDeviceAttachment(url: URL(fileURLWithPath: path), readOnly: true)))
    }
    cfg.storageDevices = disks
    try cfg.validate()
} catch { FileHandle.standardError.write(Data("pier-vm: \(error)\n".utf8)); exit(1) }

nonisolated(unsafe) var console = Data()
let lock = NSLock()
out.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if !d.isEmpty { lock.lock(); console.append(d); lock.unlock() } }

func finish() -> Never {
    if let t = tempInitrd { try? FileManager.default.removeItem(atPath: t) }
    lock.lock(); let text = String(decoding: console, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n"); lock.unlock()   // the serial console sends CRLF, which Swift treats as one character
    if ProcessInfo.processInfo.environment["PIER_VM_DEBUG"] != nil { FileHandle.standardError.write(Data(text.utf8)) }
    if requestPath != nil {
        if let b = text.range(of: "PIER-OUT-BEGIN"), let e = text.range(of: "PIER-OUT-DONE", range: b.upperBound..<text.endIndex) { print(text[b.upperBound..<e.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)); exit(0) }
        FileHandle.standardError.write(Data("pier-vm: no extraction output from the guest\n".utf8)); exit(1)
    }
    if let b = text.range(of: "PIER-VM-REPORT-BEGIN"), let e = text.range(of: "PIER-VM-REPORT-END", range: b.upperBound..<text.endIndex) {
        let json = text[b.upperBound..<e.lowerBound].split(separator: "\n").last(where: { $0.hasPrefix("{") }) ?? ""
        if !json.isEmpty { print(json); exit(0) }
    }
    FileHandle.standardError.write(Data("pier-vm: no report from the guest\n\(text.suffix(600))\n".utf8)); exit(1)
}
final class Del: NSObject, VZVirtualMachineDelegate {
    func guestDidStop(_ vm: VZVirtualMachine) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { finish() } }
    func virtualMachine(_ vm: VZVirtualMachine, didStopWithError error: any Error) { FileHandle.standardError.write(Data("pier-vm: \(error)\n".utf8)); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { finish() } }
}
let del = Del()
let vm = VZVirtualMachine(configuration: cfg); vm.delegate = del
vm.start { r in if case .failure(let e) = r { FileHandle.standardError.write(Data("pier-vm: start failed: \(e)\n".utf8)); exit(1) } }
DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { FileHandle.standardError.write(Data("pier-vm: timeout\n".utf8)); exit(124) }
RunLoop.main.run()
