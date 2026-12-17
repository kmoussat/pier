import Foundation
import FSKit
import ExtensionFoundation

@main
struct PierHelloExtension: UnaryFileSystemExtension {
    var fileSystem: FSUnaryFileSystem & FSUnaryFileSystemOperations { PierHelloFS() }
}

final class PierHelloFS: FSUnaryFileSystem, FSUnaryFileSystemOperations {
    func probeResource(resource: FSResource, replyHandler: @escaping (FSProbeResult?, Error?) -> Void) {
        replyHandler(FSProbeResult.notRecognized, nil)
    }
    func loadResource(resource: FSResource, options: FSTaskOptions, replyHandler: @escaping (FSVolume?, Error?) -> Void) {
        replyHandler(nil, NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTSUP)))
    }
    func unloadResource(resource: FSResource, options: FSTaskOptions, replyHandler: @escaping (Error?) -> Void) {
        replyHandler(nil)
    }
}
