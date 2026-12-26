import Foundation
import Testing
@testable import RemoteMic

@Suite("QR code identity")
struct QRCodeStyleTests {
    @Test func sharedQRCodeIdentityIsNeutralAndAccessible() throws {
        let source = try source("Sources/RemoteMic/QRCodeCard.swift")

        #expect(source.contains("struct QRCodeBadge"))
        #expect(source.contains("struct QRCodeImageFrame"))
        #expect(source.contains("Color.primary.opacity"))
        #expect(source.contains(".accessibilityLabel(Text(\"share.qr.accessibility_label\"))"))
        #expect(source.contains(".accessibilityHint(Text(\"share.qr.accessibility_hint\"))"))
        #expect(source.contains(".accessibilityHidden(true)"))
        #expect(source.contains("Color.white"))
        for color in [
            "Color.accentColor",
            "Color.blue",
            "Color.green",
            "Color.purple",
            "Color.orange",
        ] {
            #expect(!source.contains(color))
        }

        #expect(source.contains("Image(systemName: \"globe\")"))
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRoot.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }
}
