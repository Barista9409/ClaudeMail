// swift-tools-version: 5.10
import PackageDescription


var targets: [Target] = [
    .target(name: "ClaudeMailCore"),
    .testTarget(name: "ClaudeMailCoreTests", dependencies: ["ClaudeMailCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "ClaudeMail", dependencies: ["ClaudeMailCore"]))
targets.append(.executableTarget(name: "ClaudeMailHelper"))
#endif

let package = Package(name: "ClaudeMail", platforms: [.macOS("15.0")], targets: targets)
