// Pier spike: boot a Linux kernel + initramfs with Apple's Virtualization framework, ad-hoc signed, console on stdout.
import Foundation
import Virtualization

let a = CommandLine.arguments
guard a.count >= 3 else { print("usage: vzboot KERNEL INITRD [secondsToRun] [cmdline]"); exit(2) }
let secs = a.count > 3 ? Double(a[3]) ?? 20 : 20
let cmdline = a.count > 4 ? a[4] : "console=hvc0 quiet"
let cfg = VZVirtualMachineConfiguration()
cfg.cpuCount = 2; cfg.memorySize = 1 << 30
let boot = VZLinuxBootLoader(kernelURL: URL(fileURLWithPath: a[1]))
boot.initialRamdiskURL = URL(fileURLWithPath: a[2]); boot.commandLine = cmdline
cfg.bootLoader = boot
let out = Pipe(), inp = Pipe()
cfg.serialPorts = [{ let p = VZVirtioConsoleDeviceSerialPortConfiguration(); p.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: inp.fileHandleForReading, fileHandleForWriting: out.fileHandleForWriting); return p }()]
if a.count > 5 {
    do { let att = try VZDiskImageStorageDeviceAttachment(url: URL(fileURLWithPath: a[5]), readOnly: true); cfg.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: att)] }
    catch { print("DISK ATTACH FAILED: \(error)"); exit(1) }
}
cfg.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
do { try cfg.validate() } catch { print("VALIDATE FAILED: \(error)"); exit(1) }
print("config valid")
final class Del: NSObject, VZVirtualMachineDelegate { func guestDidStop(_ vm: VZVirtualMachine) { print("[guest stopped]"); exit(0) } }
let del = Del()
let vm = VZVirtualMachine(configuration: cfg)
vm.delegate = del
out.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if !d.isEmpty { FileHandle.standardOutput.write(d) } }
vm.start { r in switch r { case .success: print("vm started"); case .failure(let e): print("START FAILED: \(e)"); exit(1) } }
DispatchQueue.main.asyncAfter(deadline: .now() + secs) { print("\n[stopping after \(secs)s]"); exit(0) }
RunLoop.main.run()
