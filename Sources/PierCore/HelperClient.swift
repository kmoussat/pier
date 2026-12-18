import Foundation
import ServiceManagement

public enum HelperState: String, Sendable { case notRegistered, requiresApproval, enabled, notFound, unavailable }

/// App-side access to the privileged helper (SMAppService daemon + XPC).
public final class HelperClient: @unchecked Sendable {
    public static let shared = HelperClient()
    private let plistName = pierHelperMachName + ".plist"
    private var service: SMAppService { SMAppService.daemon(plistName: plistName) }

    public var state: HelperState {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound: return .notFound
        @unknown default: return .unavailable
        }
    }

    /// Registers the daemon. The user then approves it in System Settings > General > Login Items & Extensions.
    public func register() throws {
        do { try service.register() } catch { if state != .requiresApproval && state != .enabled { throw error } }
        if state == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
    public func unregister() throws { try service.unregister() }

    /// True if the helper answers within `seconds`. The state can be "enabled" while launchd still points at an old bundle (exit 78).
    public func reachable(timeout seconds: Double = 6) async -> Bool {
        await withTaskGroup(of: Bool.self) { g in
            g.addTask { await self.ping() != nil }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return false }
            let first = await g.next() ?? false; g.cancelAll(); return first
        }
    }

    /// Re-registers the helper (unregister, register). The user may have to approve it again in System Settings.
    public func repair() throws { try? service.unregister(); try register() }

    private func connection() -> NSXPCConnection {
        let c = NSXPCConnection(machServiceName: pierHelperMachName, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: PierHelperProtocol.self)
        c.resume(); return c
    }

    private func proxy<T: Sendable>(_ body: @escaping (PierHelperProtocol, @escaping (T) -> Void) -> Void, fallback: T) async -> T {
        await withCheckedContinuation { cont in
            let c = connection()
            let once = Once()
            let finish: (T) -> Void = { v in if once.first() { c.invalidate(); cont.resume(returning: v) } }
            guard let p = c.remoteObjectProxyWithErrorHandler({ _ in finish(fallback) }) as? PierHelperProtocol else { finish(fallback); return }
            body(p, finish)
        }
    }

    public func ping() async -> String? { await proxy({ p, done in p.version { done($0) } }, fallback: String?.none) }
    public func deepProbe(vid: Int, pid: Int) async -> DeepProbeResult? {
        let data: Data? = await proxy({ p, done in p.deepProbe(vid: vid, pid: pid) { done($0) } }, fallback: nil)
        return data.flatMap { try? JSONDecoder().decode(DeepProbeResult.self, from: $0) }
    }
    public func mount(source: String, fs: FSKind, volumeName: String, readOnly: Bool) async -> Result<MountResult, MountError> {
        let r: (Data?, String?) = await proxy({ p, done in p.mount(source: source, fs: fs.rawValue, volumeName: volumeName, readOnly: readOnly) { done(($0, $1)) } }, fallback: (nil, "The Pier helper is not running. Enable it first."))
        if let e = r.1 { return .failure(.failed(e)) }
        guard let d = r.0, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let mp = o["mountPoint"] as? String else { return .failure(.failed("No answer from the helper.")) }
        return .success(MountResult(mountPoint: mp, readOnly: (o["readOnly"] as? Bool) ?? false, notes: (o["notes"] as? [String]) ?? []))
    }
    public func format(wholeDisk: String, target: FormatTarget, label: String) async -> (log: String?, error: String?) {
        let r: (String?, String?) = await proxy({ p, done in p.format(wholeDisk: wholeDisk, target: target.rawValue, label: label) { done(($0, $1)) } }, fallback: (nil, "The Pier helper is not running."))
        return (r.0, r.1)
    }
    public func repair(partition: String, fs: String) async -> (log: String?, error: String?) {
        let r: (String?, String?) = await proxy({ p, done in p.repair(partition: partition, fs: fs) { done(($0, $1)) } }, fallback: (nil, "The Pier helper is not running."))
        return (r.0, r.1)
    }
    public func rescue(source: String, destination: String) async -> (json: Data?, error: String?) {
        let r: (Data?, String?) = await proxy({ p, done in p.rescue(source: source, destination: destination) { done(($0, $1)) } }, fallback: (nil, "The Pier helper is not running."))
        return (r.0, r.1)
    }
    public func unmount(_ mountPoint: String) async -> String? { await proxy({ p, done in p.unmount(mountPoint: mountPoint) { done($0) } }, fallback: "The Pier helper is not running.") }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}
