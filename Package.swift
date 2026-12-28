// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Intel builds keep supporting macOS 13; Apple silicon builds start at macOS 14.
let macOSPlatform: SupportedPlatform = ProcessInfo.processInfo.environment["RELEASE_VARIANT"] == "intel"
    ? .macOS(.v13)
    : .macOS(.v14)

let package = Package(
    name: "RemoteMic",
    platforms: [macOSPlatform],
    products: [
        .executable(name: "RemoteMic", targets: ["RemoteMic"]),
    ],
    dependencies: [
        // Part of this repository.
        .package(path: "Packages/VoiceTyping"),
    ],
    targets: [
        .executableTarget(
            name: "RemoteMic",
            dependencies: [
                "AudioExceptionGuard",
                .product(name: "VoiceTyping", package: "VoiceTyping"),
                .product(name: "VoiceTypingUI", package: "VoiceTyping"),
            ],
            path: "Sources/RemoteMic"
        ),
        .target(name: "AudioExceptionGuard", path: "Sources/AudioExceptionGuard", publicHeadersPath: "include"),
        .testTarget(name: "RemoteMicTests", dependencies: ["RemoteMic"], path: "Tests/RemoteMicTests"),
    ],
    swiftLanguageModes: [.v5]
)
