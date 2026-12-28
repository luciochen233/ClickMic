import Foundation
import Testing
@testable import VoiceTyping

@Suite struct TinyASRCatalogTests {
    private static let packs = Set(TinyASRCatalog.languages.flatMap(TinyASRCatalog.packs))

    @Test func everyLanguageHasACommonAndAnOwnPack() {
        #expect(TinyASRCatalog.languages.count == 9)
        for language in TinyASRCatalog.languages {
            let packs = TinyASRCatalog.packs(for: language)
            #expect(packs.count == 2)
            #expect(packs.first == TinyASRCatalog.common)
        }
        #expect(TinyASRCatalog.packs(for: SpeechLanguage("it")).isEmpty)
        #expect(Self.packs.count == 6)
    }

    @Test func everyFileIsPinned() {
        let files = Self.packs.flatMap(\.files)
        #expect(files.count == 7)
        #expect(Set(files.map(\.name)).count == 7)
        for file in files {
            #expect(file.sources.map(\.host) == ["raw.githubusercontent.com", "huggingface.co"])
            for source in file.sources {
                #expect(source.scheme == "https")
                #expect(source.lastPathComponent == file.name + ".gz")
                // A branch could change. A commit cannot.
                #expect(source.pathComponents.contains { $0.count == 40 && $0.allSatisfy(\.isHexDigit) })
            }
            #expect(file.sha256.count == 64 && file.sha256.allSatisfy { "0123456789abcdef".contains($0) })
            #expect(file.compression == .gzip)
            #expect(file.downloadBytes < file.bytes)
        }
    }

    @Test func languagesOfOneModelShareTheDownload() throws {
        let folder = try TemporaryFolder()
        let installer = ModelPackInstaller(
            store: ModelStore(directory: folder.url, transport: LocalFolderModelTransport(folder: folder.url)),
            languages: TinyASRCatalog.languages, packs: TinyASRCatalog.packs)
        #expect(installer.languagesSharingDownload(with: .english) == [.spanish, .brazilianPortuguese])
        #expect(installer.languagesSharingDownload(with: .french) == [.german])
        #expect(installer.languagesSharingDownload(with: .simplifiedChinese) == [.traditionalChinese])
        #expect(installer.languagesSharingDownload(with: .korean).isEmpty)
    }

    /// Set CLICKMIC_TEST_MODELS to a folder with the models, packed or not, to compare them with the catalog.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLICKMIC_TEST_MODELS"] != nil))
    func theRealModelsFit() async throws {
        let source = try #require(ProcessInfo.processInfo.environment["CLICKMIC_TEST_MODELS"])
        let folder = try TemporaryFolder()
        let store = ModelStore(
            directory: folder.url, transport: LocalFolderModelTransport(folder: URL(fileURLWithPath: source)))
        for pack in Self.packs {
            try await store.install(pack) { _ in }
            #expect(await store.isInstalled(pack))
        }
    }

    /// Set CLICKMIC_ONLINE_TESTS=1 to download the common pack (6 MB) from each source.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLICKMIC_ONLINE_TESTS"] == "1"), arguments: [0, 1])
    func theCommonPackCanBeDownloaded(source: Int) async throws {
        let folder = try TemporaryFolder()
        var pack = TinyASRCatalog.common
        for index in pack.files.indices { pack.files[index].sources = [pack.files[index].sources[source]] }
        let store = ModelStore(directory: folder.url, transport: URLSessionModelTransport())
        let progress = Recorder<Double>()
        try await store.install(pack) { progress.add($0) }
        #expect(await store.isInstalled(pack))
        #expect(progress.values.last == 1)
        #expect(progress.values.count > 2)
    }

    /// The same way the app goes: one language with everything it needs, 44 MB.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLICKMIC_ONLINE_TESTS"] == "1"))
    func aLanguageCanBeAdded() async throws {
        let folder = try TemporaryFolder()
        let store = ModelStore(directory: folder.url, transport: URLSessionModelTransport())
        let installer = ModelPackInstaller(store: store, languages: TinyASRCatalog.languages, packs: TinyASRCatalog.packs)
        let progress = Recorder<Double>()
        try await installer.install(.korean) { progress.add($0) }
        guard case .installed = await installer.state(of: .korean) else { throw LanguageInstallError.damaged }
        #expect(progress.values == progress.values.sorted())
        #expect(progress.values.last == 1)
        try await installer.remove(.korean)
        #expect(await installer.state(of: .korean) != .installed(bytes: nil))
    }
}
