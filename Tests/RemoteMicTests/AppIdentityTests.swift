import CryptoKit
import Foundation
import Testing
@testable import RemoteMic

/// Guards what makes ClickMic its own project: its name, its artwork, one credit to the
/// original app, and no network access.
struct AppIdentityTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func files(in folder: String, extensions: Set<String>) throws -> [URL] {
        let enumerator = try #require(FileManager.default.enumerator(
            at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil
        ))
        return enumerator.compactMap { $0 as? URL }.filter { extensions.contains($0.pathExtension) }
    }

    /// SHA-256 of the original project's logo and product photos, which ClickMic may not use.
    private static let originalArtwork: Set<String> = [
        "3061fdc5e3ca43d1801e9c07a0b25207b1d2d3da5e31ff799d77a1c38d9128bf",
        "faeaede5b238bd8e0dd8142c65e25686f7927b8388dcfd28b9d58e0688d7e66f",
        "569101880e6c10654fdc9eec208cd104a3f5eefb9ae32d8a3fe981620a84da5a",
        "2862f7405887d4722e32866fad3e22951086f620f4fe3afffdbd13cf97684977",
        "35604410493950b560914bd7e566dd7679ade50023cd16bd2dbc4e9aaaeb436b",
        "a42b65c701bc249cba4e080604f1e775ed3c0b4da8e73f809d0e180b8622d3fa",
        "f2d1e558ba1d05a746c78442e0b2d7e4a4f8df50a282d6bff8b02aadda03878b",
    ]

    @Test func artworkIsClickMicsOwn() throws {
        let images = try Self.files(in: "Resources", extensions: ["png", "icns"])
        #expect(images.count > 10)
        for image in images {
            let digest = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
            #expect(!Self.originalArtwork.contains(digest), "\(image.lastPathComponent) is the original logo or photo")
        }
    }

    @Test func infoPlistUsesClickMicsIdentity() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Resources/Info.plist"))
        let info = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(info["CFBundleIdentifier"] as? String == AppIdentity.bundleIdentifier)
        #expect(info["CFBundleName"] as? String == "ClickMic")
        #expect(info["CFBundleURLTypes"] == nil)
        #expect(!info.keys.contains { $0.hasPrefix("SU") || $0.hasSuffix("URL") })
        let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let tags = try #require(types.first?["UTTypeTagSpecification"] as? [String: Any])
        #expect(tags["public.filename-extension"] as? [String] == [MacConfigurationBackup.fileExtension])
    }

    /// The app credits the original project in one place, and nowhere else.
    @Test func originalNameAppearsOnlyInTheCredit() throws {
        let sources = try Self.files(in: "Sources", extensions: ["swift", "m", "h"])
        #expect(sources.count > 50)
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            #expect(!text.localizedCaseInsensitiveContains("sayall"), "\(source.lastPathComponent)")
            #expect(!text.localizedCaseInsensitiveContains("hd838a"), "\(source.lastPathComponent)")
        }
        for language in ["en", "zh-Hans"] {
            let url = Self.root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let strings = try #require(NSDictionary(contentsOf: url) as? [String: String])
            let mentions = strings.filter { $0.value.localizedCaseInsensitiveContains("sayall") }.keys.sorted()
            #expect(mentions == ["about.support.credit", "about.support.credit_description"])
        }
    }

    /// Everything that could open a network connection. Each pattern comes with a line it has
    /// to find, so that a typing error cannot quietly switch the check off.
    private static let networkPatterns: [(pattern: String, example: String)] = [
        (#"\bimport\s+(Network|CFNetwork|WebKit|MultipeerConnectivity)\b"#, "import Network"),
        (#"<(Network|CFNetwork|WebKit|MultipeerConnectivity)/"#, "#import <CFNetwork/CFNetwork.h>"),
        (#"<(sys/socket|netdb|netinet/in|curl/curl)\.h>"#, "#include <sys/socket.h>"),
        (#"\bURLSession"#, "URLSessionWebSocketTask"),
        (#"\b(NS)?URLConnection\b"#, "NSURLConnection.sendSynchronousRequest"),
        (#"\bWKWebView"#, "WKWebView(frame: .zero)"),
        (#"\bNW[A-Z][A-Za-z]+"#, "NWPathMonitor()"),
        (#"\b(NS)?NetService"#, "NetServiceBrowser()"),
        (#"Bonjour"#, "// Bonjour"),
        (#"\bMC(Session|PeerID|NearbyService)"#, "MCSession(peer: peer)"),
        (#"\bCFSocket"#, "CFSocketCreate"),
        (#"\bCF(Read|Write)?Stream"#, "CFStreamCreatePairWithSocketToHost"),
        (#"\b(NS)?(Input|Output)?Stream\b"#, "NSInputStream(url: url)"),
        (#"\bgetaddrinfo\b"#, "getaddrinfo(host, port, &hints, &result)"),
        (#"\bsocket\s*\("#, "socket(AF_INET, SOCK_STREAM, 0)"),
        (#"\bcontentsOf:\s*(NS)?URL\(string:"#, #"String(contentsOf: URL(string: "https://example.com")!)"#),
        (#"\b(curl|nscurl|wget)\b"#, #"URL(fileURLWithPath: "/usr/bin/curl")"#),
    ]

    /// Takes `NSString` because searching a long Swift string with a regular expression is slow.
    private static func firstMatch(of pattern: String, in text: NSString) -> String? {
        let range = text.range(of: pattern, options: .regularExpression)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    private static func text(of file: URL) throws -> NSString {
        try NSString(contentsOf: file, encoding: String.Encoding.utf8.rawValue)
    }

    @Test func appContainsNoNetworkCode() throws {
        for (pattern, example) in Self.networkPatterns {
            #expect(Self.firstMatch(of: pattern, in: example as NSString) != nil, "\(pattern) finds nothing")
        }
        let anyPattern = Self.networkPatterns.map(\.pattern).joined(separator: "|")
        let sources = try Self.files(in: "Sources", extensions: ["swift", "m", "mm", "c", "h"])
        #expect(sources.count > 50)
        for source in sources {
            let match = try Self.firstMatch(of: anyPattern, in: Self.text(of: source))
            #expect(match == nil, "\(source.lastPathComponent) uses \(match ?? "")")
        }
    }

    /// Names that only ever belonged to features ClickMic does not have.
    private static let absentFeatureNames = [
        "Sparkle", "SUFeedURL", "SUPublicEDKey", "appcast", "configureUpdater", "observeUpdatePreferences",
        "[Ll]ong_?[Rr]ecording", "[Cc]ontinuous_?[Rr]ecording",
        "agent-configure", "[Aa]gentConfiguration", "AIAssistantPrompt", "ai_prompt",
        "[Ll]ocalUsageLedger", "subscribeInputMonitoring",
        "portable(TransferPending|Pending)Applications", "portableApplicationRequiresVerification",
        "markPortableApplicationVerified",
        "PUBLIC_EVENT", "PublicDiagnostic", "Diagnostic(Log)?Upload", "capability_signature", "capabilitySignature",
        "private-dependencies", "PrivateFeature", "MembershipFeature", "MacroFeature",
        "PhoneRemote", "WebRemote", "SiriRemote", "AppleRemote",
    ].joined(separator: "|")

    /// Covers everything that ships or builds the app. The tests are left out: they hold the
    /// list above and old settings files.
    @Test func absentFeaturesAreNotMentioned() throws {
        var files = ["Package.swift", ".gitignore"].map(Self.root.appendingPathComponent)
        for folder in ["Sources", "Resources", "scripts", "third_party", ".github"] {
            let enumerator = try #require(FileManager.default.enumerator(
                at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil
            ))
            files += enumerator.compactMap { $0 as? URL }
        }
        var readable = 0
        for file in files {
            #expect(
                Self.firstMatch(of: Self.absentFeatureNames, in: file.lastPathComponent as NSString) == nil,
                "\(file.lastPathComponent)"
            )
            // Folders, pictures and fonts are not UTF-8 text.
            guard let text = try? Self.text(of: file) else { continue }
            readable += 1
            let match = Self.firstMatch(of: Self.absentFeatureNames, in: text)
            #expect(match == nil, "\(file.lastPathComponent) mentions \(match ?? "")")
        }
        #expect(readable > 100)
    }
}
