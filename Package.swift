// swift-tools-version:6.0
import PackageDescription
import Foundation

// Universal libusb built by Scripts/build-deps.sh (ThirdParty/out), else Homebrew's.
let tp = Context.packageDirectory + "/ThirdParty/out"
let useBundledUSB = FileManager.default.fileExists(atPath: tp + "/lib/libusb-1.0.a")

let package = Package(
    name: "Pier",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PierCore", targets: ["PierCore"]),
        .executable(name: "pier", targets: ["pier"]),
        .executable(name: "PierApp", targets: ["PierApp"]),
        .executable(name: "pier-helper", targets: ["PierHelper"]),
        .executable(name: "pier-vm", targets: ["PierVM"]),
    ],
    targets: [
        // Optional low-level SCSI probe over libusb (Bulk-Only Transport). Needs `brew install libusb`.
        .target(
            name: "CDeepProbe",
            cSettings: [.unsafeFlags(useBundledUSB ? ["-I" + tp + "/include"] : ["-I/opt/homebrew/include", "-I/usr/local/include"])],
            linkerSettings: useBundledUSB
                ? [.unsafeFlags([tp + "/lib/libusb-1.0.a"]), .linkedFramework("IOKit"), .linkedFramework("CoreFoundation"), .linkedFramework("Security")]
                : [.unsafeFlags(["-L/opt/homebrew/lib", "-L/usr/local/lib"]), .linkedLibrary("usb-1.0")]
        ),
        .target(
            name: "PierCore",
            dependencies: ["CDeepProbe"],
            resources: [.process("Resources")]
        ),
        .executableTarget(name: "pier", dependencies: ["PierCore"]),
        .executableTarget(name: "PierApp", dependencies: ["PierCore"]),
        .executableTarget(name: "PierHelper", dependencies: ["PierCore"]),
        .executableTarget(name: "PierVM"),
        .testTarget(name: "PierCoreTests", dependencies: ["PierCore"]),
    ]
)
