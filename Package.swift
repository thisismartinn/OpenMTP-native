// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenMTPNative",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OpenMTPNative", targets: ["OpenMTPNative"]),
        .executable(name: "kalam-swift-probe", targets: ["KalamProbe"]),
        .library(name: "KalamBridge", targets: ["KalamBridge"]),
        .library(name: "MTPDomain", targets: ["MTPDomain"]),
    ],
    targets: [
        // Pure domain: models, session protocol, errors, in-memory mock.
        .target(name: "MTPDomain", path: "Sources/MTPDomain"),

        // Swift <-> Kalam (Go c-shared) bridge. The dylib is dlopen'ed at
        // runtime (same pattern upstream uses via koffi), so there is no
        // link-time dependency on Vendor/lib.
        .target(
            name: "KalamBridge",
            dependencies: ["MTPDomain"],
            path: "Sources/KalamBridge"
        ),

        // Dev CLI: Phase 2 exit test. Lists a real device's root folder.
        .executableTarget(
            name: "KalamProbe",
            dependencies: ["KalamBridge", "MTPDomain"],
            path: "Sources/KalamProbe"
        ),

        // The AppKit application (Phase 3+).
        .executableTarget(
            name: "OpenMTPNative",
            dependencies: ["MTPDomain", "KalamBridge"],
            path: "Sources/OpenMTPNative"
        ),

        .testTarget(
            name: "MTPDomainTests",
            dependencies: ["MTPDomain", "KalamBridge"],
            path: "Tests/MTPDomainTests",
            resources: [.process("Fixtures")]
        ),
    ]
)
