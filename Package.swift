// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pier",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PierCore", targets: ["PierCore"]),
        .executable(name: "pier", targets: ["pier"]),
        .executable(name: "PierApp", targets: ["PierApp"]),
        .executable(name: "pier-helper", targets: ["PierHelper"]),
    ],
    targets: [
        // Optional low-level SCSI probe over libusb (Bulk-Only Transport). Needs `brew install libusb`.
        .target(
            name: "CDeepProbe",
            cSettings: [.unsafeFlags(["-I/opt/homebrew/include", "-I/usr/local/include"])],
            linkerSettings: [.unsafeFlags(["-L/opt/homebrew/lib", "-L/usr/local/lib"]), .linkedLibrary("usb-1.0")]
        ),
        .target(
            name: "PierCore",
            dependencies: ["CDeepProbe"],
            resources: [.process("Resources")]
        ),
        .executableTarget(name: "pier", dependencies: ["PierCore"]),
        .executableTarget(name: "PierApp", dependencies: ["PierCore"]),
        .executableTarget(name: "PierHelper", dependencies: ["PierCore"]),
        .testTarget(name: "PierCoreTests", dependencies: ["PierCore"]),
    ]
)
