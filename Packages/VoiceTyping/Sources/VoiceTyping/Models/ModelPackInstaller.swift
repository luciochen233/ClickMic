import Foundation

/// Installs languages whose files are kept in a `ModelStore`.
public struct ModelPackInstaller: SpeechLanguageInstaller {
    let store: ModelStore
    let languages: [SpeechLanguage]
    let packs: @Sendable (SpeechLanguage) -> [ModelPack]
    private let installs = RunningInstalls()

    /// `packs` names everything a language needs. Packs can be shared between languages.
    public init(
        store: ModelStore, languages: [SpeechLanguage],
        packs: @escaping @Sendable (SpeechLanguage) -> [ModelPack]
    ) {
        self.store = store
        self.languages = languages
        self.packs = packs
    }

    /// The size of an installed language includes the packs it shares with others.
    public func state(of language: SpeechLanguage) async -> LanguageInstallState {
        guard isSupported(language) else { return .unsupported }
        if let progress = await progress(of: language) { return .installing(progress: progress) }
        var isInstalled = true
        var bytes: Int64 = 0
        var missingBytes: Int64 = 0
        for pack in packs(language) {
            if let installed = await store.installedBytes(of: pack) {
                bytes += installed
            } else {
                isInstalled = false
                missingBytes += await store.missingDownloadBytes(of: pack)
            }
        }
        return isInstalled ? .installed(bytes: bytes) : .notInstalled(downloadBytes: missingBytes)
    }

    public func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] {
        let own = ownPacks(of: language)
        return languages.filter { $0 != language && !own.isDisjoint(with: ownPacks(of: $0)) }
    }

    public func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard isSupported(language) else { throw LanguageInstallError.failed("unsupported language") }
        let meter = ProgressMeter()
        meter.add(progress)
        let id = installs.begin(ownPacks(of: language), meter)
        defer { installs.end(id) }

        let packs = packs(language)
        var sizes: [ModelPack: Int64] = [:]
        for pack in packs { sizes[pack] = await store.missingDownloadBytes(of: pack) }
        let total = Double(max(sizes.values.reduce(0, +), 1))
        var done = 0.0
        for pack in packs {
            guard !installs.isStopped(id) else { throw LanguageInstallError.cancelled }
            let (before, size) = (done, Double(sizes[pack] ?? 0))
            try await store.install(pack) { meter.update((before + size * $0) / total) }
            done += size
        }
        // The language could have been removed in the meantime.
        guard !installs.isStopped(id), await isInstalled(language) else { throw LanguageInstallError.cancelled }
        meter.update(1)
    }

    /// Languages that share a download go together. What another installed language needs stays.
    public func remove(_ language: SpeechLanguage) async throws {
        let going = [language] + languagesSharingDownload(with: language)
        installs.stop(ownPacks(of: language))
        var needed: Set<ModelPack> = []
        for other in languages where !going.contains(other) {
            let isInUse = if await progress(of: other) != nil { true } else { await isInstalled(other) }
            if isInUse { needed.formUnion(packs(other)) }
        }
        for pack in Set(going.flatMap(packs)).subtracting(needed) { try await store.remove(pack) }
    }

    private func isSupported(_ language: SpeechLanguage) -> Bool {
        languages.contains(language) && !packs(language).isEmpty
    }

    private func isInstalled(_ language: SpeechLanguage) async -> Bool {
        for pack in packs(language) {
            guard await store.isInstalled(pack) else { return false }
        }
        return isSupported(language)
    }

    /// Without the packs that every language needs. If there are no others, all languages share one download.
    private func ownPacks(of language: SpeechLanguage) -> Set<ModelPack> {
        let all = Set(packs(language))
        let own = all.filter { pack in !languages.allSatisfy { packs($0).contains(pack) } }
        return own.isEmpty ? all : own
    }

    /// Nil if nobody is installing the language, or another one with the same download.
    private func progress(of language: SpeechLanguage) async -> Double? {
        let own = ownPacks(of: language)
        if let progress = installs.progress(of: own) { return progress }
        // Another installer can be using the same store.
        var progress: Double?
        for pack in own { progress = await store.progress(of: pack) ?? progress }
        return progress
    }
}

/// The languages that are being installed right now, also while a pack is on its way that they share with all others.
private final class RunningInstalls: @unchecked Sendable {
    private struct Install {
        let packs: Set<ModelPack>
        let meter: ProgressMeter
        var isStopped = false
    }

    private let lock = NSLock()
    private var installs: [UUID: Install] = [:]

    func begin(_ packs: Set<ModelPack>, _ meter: ProgressMeter) -> UUID {
        let id = UUID()
        lock.withLock { installs[id] = Install(packs: packs, meter: meter) }
        return id
    }

    func end(_ id: UUID) {
        lock.withLock { installs[id] = nil }
    }

    func stop(_ packs: Set<ModelPack>) {
        lock.withLock {
            for (id, install) in installs where !install.packs.isDisjoint(with: packs) { installs[id]?.isStopped = true }
        }
    }

    func isStopped(_ id: UUID) -> Bool {
        lock.withLock { installs[id]?.isStopped ?? true }
    }

    func progress(of packs: Set<ModelPack>) -> Double? {
        lock.withLock {
            installs.values.filter { !$0.isStopped && !$0.packs.isDisjoint(with: packs) }.map(\.meter.value).max()
        }
    }
}
