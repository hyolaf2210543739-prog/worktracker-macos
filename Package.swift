// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WorkTracker",
    platforms: [.macOS(.v14)],
    dependencies: [
        // SideStore 2026 新版 AltSign（纯 Swift 源码包，自带 corecrypto 桥，解决 macOS 26 上 ccsrp 崩溃）
        .package(name: "AltSign", path: "Vendor/AltSign"),
    ],
    targets: [
        .executableTarget(
            name: "WorkTracker",
            dependencies: [
                .product(name: "AltSign-Dynamic", package: "AltSign"),
                .product(name: "OpenSSL", package: "AltSign"),
            ],
            path: "WorkTracker"
        ),
        .testTarget(
            name: "WorkTrackerTests",
            dependencies: ["WorkTracker"],
            path: "WorkTrackerTests"
        ),
    ]
)
