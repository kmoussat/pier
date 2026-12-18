import Foundation

public let pierHelperMachName = "io.github.kmoussat.pier.helper"
public let pierAppIdentifier = "io.github.kmoussat.pier"

/// XPC interface of the privileged helper (a launchd daemon registered with SMAppService).
/// Every method is validated by the helper: it only touches external USB disks, only under /Volumes/Pier-*, and refuses anything a policy blocks.
@objc public protocol PierHelperProtocol {
    func version(reply: @escaping (String) -> Void)
    /// Read-only SCSI self-check. Reply is JSON of DeepProbeResult, or nil if refused.
    func deepProbe(vid: Int, pid: Int, reply: @escaping (Data?) -> Void)
    /// Mounts a partition with ntfs-3g / fuse2fs on FUSE-T. Reply: (JSON {mountPoint, readOnly, notes}, error text).
    func mount(source: String, fs: String, volumeName: String, readOnly: Bool, reply: @escaping (Data?, String?) -> Void)
    func unmount(mountPoint: String, reply: @escaping (String?) -> Void)
    /// Erases a whole external USB disk. Refused for internal disks, disk images, policy-blocked devices. Reply: (log, error).
    func format(wholeDisk: String, target: String, label: String, reply: @escaping (String?, String?) -> Void)
    func repair(partition: String, fs: String, reply: @escaping (String?, String?) -> Void)
    /// Read-only image of an external USB disk into a NEW file under the console user's home folder. Reply: (JSON report, error).
    func rescue(source: String, destination: String, reply: @escaping (Data?, String?) -> Void)
}
