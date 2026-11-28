// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RackGlance",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RackCore", targets: ["RackCore"]),
        .library(name: "RackStore", targets: ["RackStore"]),
        .library(name: "RackSSH", targets: ["RackSSH"]),
    ],
    targets: [
        .target(name: "RackCore", resources: [.copy("Resources/collector.sh")]),
        .target(name: "RackStore", dependencies: ["RackCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "RackSSH", dependencies: ["RackCore"]),
        .testTarget(name: "RackCoreTests", dependencies: ["RackCore"]),
        .testTarget(name: "RackStoreTests", dependencies: ["RackStore"]),
        .testTarget(name: "RackSSHTests", dependencies: ["RackSSH"], exclude: ["fake-ssh.sh"]),
    ]
)
