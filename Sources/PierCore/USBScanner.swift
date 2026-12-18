import Foundation
import IOKit

/// Unprivileged scanner: walks the IOKit registry for USB devices that expose a mass-storage interface.
public enum USBScanner {
    private static func str(_ e: io_registry_entry_t, _ key: String) -> String? {
        IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }
    private static func int(_ e: io_registry_entry_t, _ key: String) -> Int? {
        (IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
    }
    private static func className(_ e: io_registry_entry_t) -> String {
        var buf = [CChar](repeating: 0, count: 128); IOObjectGetClass(e, &buf); return String(cString: buf)
    }
    private static func entryName(_ e: io_registry_entry_t) -> String {
        var buf = [CChar](repeating: 0, count: 128); IORegistryEntryGetName(e, &buf); return String(cString: buf)
    }

    /// All descendants (service plane), recursively.
    private static func descendants(of root: io_registry_entry_t) -> [io_registry_entry_t] {
        var out: [io_registry_entry_t] = []
        var it: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return out }
        while case let e = IOIteratorNext(it), e != 0 { out.append(e) }
        IOObjectRelease(it)
        return out
    }

    private static func parentNames(of dev: io_registry_entry_t) -> [String] {
        var names: [String] = []
        var cur = dev
        IOObjectRetain(cur)
        while true {
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(cur, kIOServicePlane, &parent) != KERN_SUCCESS || parent == 0 { IOObjectRelease(cur); break }
            IOObjectRelease(cur); cur = parent
            if className(cur) == "IOUSBHostDevice" { names.append(entryName(cur).components(separatedBy: "@").first ?? "") }
        }
        return names
    }

    static func linkSpeed(_ bps: Int?) -> String? {
        guard let b = bps, b > 0 else { return nil }
        return b >= 1_000_000_000 ? String(format: "%g Gb/s", Double(b) / 1e9) : String(format: "%g Mb/s", Double(b) / 1e6)
    }
    static func speedString(_ code: Int?) -> String {
        switch code { case 0?: return "1.5 Mb/s"; case 1?: return "12 Mb/s"; case 2?: return "480 Mb/s"; case 3?: return "5 Gb/s"; case 4?: return "10 Gb/s"; case 5?: return "20 Gb/s"; default: return "unknown" }
    }

    public static func scan() -> [USBStorageDevice] {
        var result: [USBStorageDevice] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return [] }
        let mounts = MountTable.current()
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            // Only interfaces that are direct children of this device belong to it (hubs list their attached devices below them).
            var ifaceClass: Int?, ifaceProto: Int?
            var classes: [String] = [], bsd: [String] = []
            var allClasses: [Int] = []
            var childIt: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(dev, kIOServicePlane, &childIt) == KERN_SUCCESS {
                while case let child = IOIteratorNext(childIt), child != 0 {
                    defer { IOObjectRelease(child) }
                    guard className(child) == "IOUSBHostInterface", let ic = int(child, "bInterfaceClass") else { continue }
                    allClasses.append(ic)
                    if ic == 8 || ifaceClass == nil { ifaceClass = ic; ifaceProto = int(child, "bInterfaceProtocol") }
                    guard ic == 8 else { continue }
                    let sub = descendants(of: child)
                    for k in sub {
                        let c = className(k)
                        classes.append(c)
                        if c == "IOMedia", let n = str(k, "BSD Name") { bsd.append(n) }
                        IOObjectRelease(k)
                    }
                    classes.append("IOUSBHostInterface")
                }
                IOObjectRelease(childIt)
            }
            guard ifaceClass == 8 else { continue }
            let vid = int(dev, "idVendor") ?? 0, pid = int(dev, "idProduct") ?? 0
            let mountPoints = bsd.compactMap { mounts[$0] }
            result.append(USBStorageDevice(
                name: str(dev, "USB Product Name") ?? entryName(dev),
                vendorName: str(dev, "USB Vendor Name") ?? "",
                vendorID: vid, productID: pid, locationID: int(dev, "locationID") ?? 0,
                speed: linkSpeed(int(dev, "UsbLinkSpeed")) ?? speedString(int(dev, "Device Speed")),
                requestedPowerMA: int(dev, "UsbPowerSinkAllocation"),
                behindHubs: parentNames(of: dev),
                interfaceClass: ifaceClass, interfaceProtocol: ifaceProto,
                driverClasses: Array(Set(classes)).sorted(), bsdNames: bsd.sorted(), mountPoints: mountPoints, allInterfaceClasses: allClasses))
        }
        IOObjectRelease(it)
        return result
    }
}

enum MountTable {
    /// BSD name (e.g. "disk4s1") -> mount point.
    static func current() -> [String: String] {
        var ptr: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&ptr, MNT_NOWAIT)
        var map: [String: String] = [:]
        guard let p = ptr, n > 0 else { return map }
        for i in 0..<Int(n) {
            var fs = p[i]
            let from = withUnsafePointer(to: &fs.f_mntfromname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            let on = withUnsafePointer(to: &fs.f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
            if from.hasPrefix("/dev/") { map[String(from.dropFirst(5))] = on }
        }
        return map
    }
}
