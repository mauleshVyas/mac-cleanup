// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "XcodeCleanup",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "XcodeCleanupApp", targets: ["XcodeCleanupApp"])
    ],
    targets: [
        .target(
            name: "XcodeCleanupCore",
            resources: [
                .copy("Resources/xcode_disk_cleanup.py")
            ]
        ),
        .executableTarget(
            name: "XcodeCleanupApp",
            dependencies: ["XcodeCleanupCore"]
        ),
        .testTarget(
            name: "XcodeCleanupCoreTests",
            dependencies: ["XcodeCleanupCore"]
        ),
        .testTarget(
            name: "XcodeCleanupAppTests",
            dependencies: ["XcodeCleanupApp", "XcodeCleanupCore"]
        )
    ]
)
