import Foundation
import Testing
@testable import VoiceTyping

@Suite(.timeLimit(.minutes(1))) struct ModelPackInstallerTests {
    private static let common = ModelPack(id: "common", files: [.test("common", .noise(10_000, seed: 1))])
    private static let latin = ModelPack(id: "latin", files: [.test("latin", .noise(30_000, seed: 2))])
    private static let chinese = ModelPack(id: "chinese", files: [.test("chinese", .noise(20_000, seed: 3))])
    private static let japanese = ModelPack(id: "japanese", files: [.test("japanese", .noise(20_000, seed: 4))])
    private static let languages: [SpeechLanguage] = [.english, .spanish, .simplifiedChinese, .traditionalChinese, .japanese]

    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    @Sendable private static func packs(_ language: SpeechLanguage) -> [ModelPack] {
        switch language {
        case .english, .spanish: [common, latin]
        case .simplifiedChinese, .traditionalChinese: [common, chinese]
        case .japanese: [common, japanese]
        default: []
        }
    }

    private static func content(_ url: URL) -> Data {
        let seeds: [String: UInt64] = ["common.gz": 1, "latin.gz": 2, "chinese.gz": 3, "japanese.gz": 4]
        let sizes: [String: Int] = ["common.gz": 10_000, "latin.gz": 30_000]
        return .noise(sizes[url.lastPathComponent] ?? 20_000, seed: seeds[url.lastPathComponent]!).gzipped
    }

    private func installer(_ transport: any ModelTransport) -> ModelPackInstaller {
        ModelPackInstaller(
            store: ModelStore(directory: folder.url, transport: transport), languages: Self.languages, packs: Self.packs)
    }

    private var working: StubTransport { StubTransport { url, _ in Self.content(url) } }

    /// The packs on the disk.
    private var installed: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { !$0.hasPrefix(".") }.sorted() }
    }

    @Test func sizesAreWhatIsReallyStillToBeDownloaded() async throws {
        let installer = installer(working)
        let both = Self.common.downloadBytes + Self.latin.downloadBytes
        #expect(await installer.state(of: .english) == .notInstalled(downloadBytes: both))
        try await installer.install(.japanese) { _ in }
        #expect(await installer.state(of: .japanese) == .installed(bytes: 30_000))
        #expect(await installer.state(of: .english) == .notInstalled(downloadBytes: Self.latin.downloadBytes))
        // Without the common pack no language is complete.
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("common"))
        #expect(await installer.state(of: .japanese) == .notInstalled(downloadBytes: Self.common.downloadBytes))
    }

    @Test func otherLanguagesAreUnsupported() async {
        let transport = working
        let installer = installer(transport)
        #expect(await installer.state(of: .korean) == .unsupported)
        #expect(installer.languagesSharingDownload(with: .korean).isEmpty)
        #expect(await installError { try await installer.install(.korean) { _ in } } == .failed("unsupported language"))
        #expect(await installError { try await installer.remove(.korean) } == nil)
        #expect(transport.requests.isEmpty)
    }

    @Test func languagesWithTheSameOwnPackShareADownload() {
        let installer = installer(working)
        #expect(installer.languagesSharingDownload(with: .english) == [.spanish])
        #expect(installer.languagesSharingDownload(with: .traditionalChinese) == [.simplifiedChinese])
        #expect(installer.languagesSharingDownload(with: .japanese).isEmpty)
    }

    @Test func oneModelForAllLanguagesIsShared() async throws {
        let languages: [SpeechLanguage] = [.english, .german, .french]
        let installer = ModelPackInstaller(
            store: ModelStore(directory: folder.url, transport: working), languages: languages, packs: { _ in [Self.latin] })
        #expect(installer.languagesSharingDownload(with: .german) == [.english, .french])
        try await installer.install(.german) { _ in }
        #expect(await installer.state(of: .french) == .installed(bytes: 30_000))
        try await installer.remove(.english)
        #expect(try installed.isEmpty)
    }

    @Test func oneProgressCoversAllPacks() async throws {
        let installer = installer(StubTransport { url, progress in
            let data = Self.content(url)
            for part in 1...3 {
                progress(Int64(data.count * part / 3))
                try await Task.sleep(for: .milliseconds(55))
            }
            return data
        })
        let progress = Recorder<Double>()
        try await installer.install(.english) { progress.add($0) }
        let values = progress.values
        #expect(values.first == 0)
        #expect(values.last == 1)
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
        // The common pack is a quarter of the whole.
        #expect(values.contains { abs($0 - 0.25) < 0.02 })
        #expect(values.contains { $0 > 0.3 && $0 < 0.9 })
    }

    @Test func whoSharesADownloadIsBeingInstalledToo() async throws {
        let gate = Gate()
        let transport = StubTransport { url, progress in
            // Stops in the common pack.
            progress(5_000)
            try await gate.pass()
            return Self.content(url)
        }
        let installer = installer(transport)
        let progress = Recorder<Double>()
        let install = Task { await installError { try await installer.install(.english) { progress.add($0) } } }
        #expect(try await eventually { progress.values.count == 2 })
        let state = LanguageInstallState.installing(progress: progress.values[1])
        #expect(await installer.state(of: .english) == state)
        #expect(await installer.state(of: .spanish) == state)
        #expect(await installer.state(of: .japanese)
            == .notInstalled(downloadBytes: Self.common.downloadBytes + Self.japanese.downloadBytes))
        // A second language joins the common pack. Nothing is downloaded twice.
        let other = Task { await installError { try await installer.install(.japanese) { _ in } } }
        #expect(try await eventually { if case .installing = await installer.state(of: .japanese) { true } else { false } })
        gate.open()
        #expect(await install.value == nil)
        #expect(await other.value == nil)
        #expect(transport.requests.map(\.lastPathComponent).sorted() == ["common.gz", "japanese.gz", "latin.gz"])
        #expect(await installer.state(of: .spanish) == .installed(bytes: 40_000))
    }

    @Test func anotherInstallerOfTheSameStoreSeesTheDownload() async throws {
        let gate = Gate()
        let store = ModelStore(directory: folder.url, transport: StubTransport { url, _ in
            if url.lastPathComponent == "japanese.gz" { try await gate.pass() }
            return Self.content(url)
        })
        let (one, two) = (
            ModelPackInstaller(store: store, languages: Self.languages, packs: Self.packs),
            ModelPackInstaller(store: store, languages: Self.languages, packs: Self.packs)
        )
        let install = Task { await installError { try await one.install(.japanese) { _ in } } }
        #expect(try await eventually { await two.state(of: .japanese) == .installing(progress: 0) })
        gate.open()
        #expect(await install.value == nil)
        #expect(await two.state(of: .japanese) == .installed(bytes: 30_000))
    }

    @Test func aCancelledInstallKeepsWhatIsComplete() async throws {
        let gate = Gate()
        let transport = StubTransport { url, _ in
            if url.lastPathComponent == "latin.gz" { try await gate.pass() }
            return Self.content(url)
        }
        let installer = installer(transport)
        let install = Task { await installError { try await installer.install(.english) { _ in } } }
        #expect(try await eventually { transport.requests.count == 2 })
        install.cancel()
        #expect(await install.value == .cancelled)
        #expect(await installer.state(of: .english) == .notInstalled(downloadBytes: Self.latin.downloadBytes))
        #expect(try installed == ["common"])
    }

    @Test func languagesThatShareADownloadGoTogether() async throws {
        let installer = installer(working)
        for language in [SpeechLanguage.english, .japanese] { try await installer.install(language) { _ in } }
        #expect(await installer.state(of: .spanish) == .installed(bytes: 40_000))
        try await installer.remove(.spanish)
        #expect(try installed == ["common", "japanese"])
        #expect(await installer.state(of: .english) == .notInstalled(downloadBytes: Self.latin.downloadBytes))
        #expect(await installer.state(of: .japanese) == .installed(bytes: 30_000))
        // The common pack goes with the last language.
        try await installer.remove(.japanese)
        #expect(try installed.isEmpty)
    }

    @Test func removingKeepsWhatARunningInstallNeeds() async throws {
        let gate = Gate()
        let transport = StubTransport { url, _ in
            if url.lastPathComponent == "japanese.gz" { try await gate.pass() }
            return Self.content(url)
        }
        let installer = installer(transport)
        try await installer.install(.english) { _ in }
        let install = Task { await installError { try await installer.install(.japanese) { _ in } } }
        #expect(try await eventually { transport.requests.count == 3 })
        try await installer.remove(.english)
        gate.open()
        #expect(await install.value == nil)
        #expect(await installer.state(of: .japanese) == .installed(bytes: 30_000))
        #expect(try installed == ["common", "japanese"])
    }

    @Test func removingStopsTheInstallOfTheSameLanguage() async throws {
        let gate = Gate()
        let transport = StubTransport { url, _ in
            // Both languages wait for the common pack.
            if url.lastPathComponent == "common.gz" { try await gate.pass() }
            return Self.content(url)
        }
        let installer = installer(transport)
        let english = Task { await installError { try await installer.install(.english) { _ in } } }
        let japanese = Task { await installError { try await installer.install(.japanese) { _ in } } }
        #expect(try await eventually {
            var count = 0
            for language in [SpeechLanguage.english, .japanese] {
                if case .installing = await installer.state(of: language) { count += 1 }
            }
            return count == 2
        })
        try await installer.remove(.spanish)
        gate.open()
        #expect(await english.value == .cancelled)
        #expect(await japanese.value == nil)
        #expect(try installed == ["common", "japanese"])
    }
}
