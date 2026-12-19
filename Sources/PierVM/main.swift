// pier-vm: boots the embedded Linux guest with Apple's Virtualization framework and prints the guest's JSON scan report on stdout.
// usage: pier-vm KERNEL INITRD DISK_IMAGE [CLAMDB_IMAGE] [--timeout SECONDS]
// The guest has no network device and no shared folders; the disk (and signature disk) are attached read-only.
import Foundation
import Virtualization

var args = Array(CommandLine.arguments.dropFirst())
var timeout = 600.0
if let i = args.firstIndex(of: "--timeout"), i + 1 < args.count { timeout = Double(args[i + 1]) ?? 600; args.removeSubrange(i...(i + 1)) }
guard args.count >= 3 else { FileHandle.standardError.write(Data("usage: pier-vm KERNEL INITRD DISK_IMAGE [CLAMDB_IMAGE] [--timeout S]\n".utf8)); exit(2) }

let cfg = VZVirtualMachineConfiguration()
cfg.cpuCount = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)); cfg.memorySize = 3 << 30
let boot = VZLinuxBootLoader(kernelURL: URL(fileURLWithPath: args[0]))
boot.initialRamdiskURL = URL(fileURLWithPath: args[1]); boot.commandLine = "console=hvc0 quiet loglevel=0"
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
    lock.lock(); let text = String(decoding: console, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n"); lock.unlock()   // the serial console sends CRLF, which Swift treats as one character
    if ProcessInfo.processInfo.environment["PIER_VM_DEBUG"] != nil { FileHandle.standardError.write(Data(text.utf8)) }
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
