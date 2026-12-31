import CryptoKit
import Foundation
import Testing
@testable import RemoteMic

/// Guards what makes ClickMic its own project: its name, its artwork, one credit to the
/// original app, and a single file that goes online.
struct AppIdentityTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Everything in a folder, except what a build leaves there.
    private static func files(in folder: String) throws -> [URL] {
        let enumerator = try #require(FileManager.default.enumerator(
            at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil
        ))
        return enumerator.compactMap { item in
            guard let url = item as? URL else { return nil }
            guard ![".build", "target"].contains(url.lastPathComponent) else {
                enumerator.skipDescendants()
                return nil
            }
            return url
        }
    }

    private static func files(in folder: String, extensions: Set<String>) throws -> [URL] {
        try files(in: folder).filter { extensions.contains($0.pathExtension) }
    }

    /// All code that ends up in the app.
    private static func appSources() throws -> [URL] {
        let folders = ["Sources", "Packages/VoiceTyping/Sources", "helpers", "third_party"]
        let sources = try folders.flatMap {
            try files(in: $0, extensions: ["swift", "m", "mm", "c", "h", "rs"])
        }
        #expect(sources.count > 100)
        return sources
    }

    private static func path(of file: URL) -> String {
        String(file.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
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
        for source in try Self.appSources() {
            let text = try String(contentsOf: source, encoding: .utf8)
            #expect(!text.localizedCaseInsensitiveContains("sayall"), "\(source.lastPathComponent)")
            #expect(!text.localizedCaseInsensitiveContains("hd838a"), "\(source.lastPathComponent)")
        }
        for (language, texts) in try allTexts() {
            let mentions = texts.filter { $0.value.localizedCaseInsensitiveContains("sayall") }.keys.sorted()
            #expect(mentions == ["about.support.credit", "about.support.credit_description"], "\(language)")
        }
    }

    /// Everything that could open a network connection. Each pattern comes with a line it has
    /// to find, so that a typing error cannot quietly switch the check off.
    private static let networkPatterns: [(pattern: String, example: String)] = [
        (#"\bimport\s+(Network|CFNetwork|WebKit|MultipeerConnectivity)\b"#, "import Network"),
        (#"<(Network|CFNetwork|WebKit|MultipeerConnectivity)/"#, "#import <CFNetwork/CFNetwork.h>"),
        (#"<(sys/socket|netdb|netinet/in|curl/curl)\.h>"#, "#include <sys/socket.h>"),
        // The app may name `URLSessionModelTransport`, the type in the one file that goes online.
        (#"\bURLSession(?!ModelTransport\b)"#, "URLSessionWebSocketTask"),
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
    private static let rustNetworkPatterns: [(pattern: String, example: String)] = [
        (#"\bstd::(net|os::unix::net)\b"#, "use std::net::TcpStream;"),
        (#"\b(Tcp|Udp|Unix)(Stream|Listener|Socket|Datagram)\b"#, "UdpSocket::bind(address)"),
        (#"\b(getaddrinfo|reqwest|hyper|curl)\b"#, #"Command::new("curl")"#),
    ]

    /// Downloads the languages for voice typing that a person adds.
    private static let onlineFile = "Packages/VoiceTyping/Sources/VoiceTyping/Models/ModelDownload.swift"

    /// Takes `NSString` because searching a long Swift string with a regular expression is slow.
    private static func firstMatch(of pattern: String, in text: NSString) -> String? {
        let range = text.range(of: pattern, options: .regularExpression)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    private static func text(of file: URL) throws -> NSString {
        try NSString(contentsOf: file, encoding: String.Encoding.utf8.rawValue)
    }

    @Test func onlyTheModelDownloadGoesOnline() throws {
        for (pattern, example) in Self.networkPatterns + Self.rustNetworkPatterns {
            #expect(Self.firstMatch(of: pattern, in: example as NSString) != nil, "\(pattern) finds nothing")
        }
        let anyPattern = Self.networkPatterns.map(\.pattern).joined(separator: "|")
        // In plain C there is no class `Stream`, but the word is in comments.
        let anyCPattern = Self.networkPatterns.map(\.pattern).filter { !$0.contains("Output)?Stream") }.joined(separator: "|")
        let anyRustPattern = Self.rustNetworkPatterns.map(\.pattern).joined(separator: "|")
        for source in try Self.appSources() where Self.path(of: source) != Self.onlineFile {
            let pattern = ["rs": anyRustPattern, "c": anyCPattern][source.pathExtension] ?? anyPattern
            let match = try Self.firstMatch(of: pattern, in: Self.text(of: source))
            #expect(match == nil, "\(source.lastPathComponent) uses \(match ?? "")")
        }
    }

    /// The addresses of the speech models are in the lists of the engines, and each belongs to one of three servers.
    @Test func voiceTypingOnlyKnowsTheAddressesOfItsModels() throws {
        let engines = "Packages/VoiceTyping/Sources/VoiceTyping/Engines/"
        let catalogs = [
            "TinyASR/TinyASRCatalog.swift", "Qwen3ASR/Qwen3ASRCatalog.swift",
            "CohereTranscribe/CohereTranscribeCatalog.swift",
        ].map { engines + $0 }
        let servers = ["https://github.com/", "https://raw.githubusercontent.com/", "https://huggingface.co/"]
        let address = #"\b[A-Za-z][A-Za-z0-9+.-]*://[^\s"]*"#
        for source in try Self.appSources() where Self.path(of: source).hasPrefix("Packages/") {
            let text = try Self.text(of: source)
            let found = try NSRegularExpression(pattern: address)
                .matches(in: text as String, range: NSRange(location: 0, length: text.length))
                .map { text.substring(with: $0.range) }
            if catalogs.contains(Self.path(of: source)) {
                #expect(!found.isEmpty)
                #expect(found.allSatisfy { address in servers.contains { address.hasPrefix($0) } }, "\(found)")
            } else {
                #expect(found.isEmpty, "\(source.lastPathComponent) has the address \(found.first ?? "")")
            }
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
        let folders = [
            "Sources", "Packages/VoiceTyping/Sources", "helpers", "Resources", "scripts", "third_party", ".github",
        ]
        for folder in folders {
            files += try Self.files(in: folder)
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
