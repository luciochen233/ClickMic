// swift-tools-version: 6.2
import PackageDescription

// Voice typing as a component of its own: sound in, text out. It knows nothing about remotes or ClickMic.
let package = Package(
    name: "VoiceTyping",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "VoiceTyping", targets: ["VoiceTyping"]),
        .library(name: "VoiceTypingUI", targets: ["VoiceTypingUI"]),
    ],
    targets: [
        .target(name: "VoiceTyping"),
        .target(name: "VoiceTypingUI", dependencies: ["VoiceTyping"]),
        // Stands in for a real speech helper in the tests. Not part of any product.
        .executableTarget(name: "FakeSpeechHelper", dependencies: ["VoiceTyping"]),
        // Draws the preview into pictures: swift run PreviewStudio <folder>
        .executableTarget(name: "PreviewStudio", dependencies: ["VoiceTypingUI"]),
        .testTarget(name: "VoiceTypingTests", dependencies: ["VoiceTyping", "FakeSpeechHelper"]),
        .testTarget(name: "VoiceTypingUITests", dependencies: ["VoiceTypingUI"]),
    ],
    swiftLanguageModes: [.v6]
)
