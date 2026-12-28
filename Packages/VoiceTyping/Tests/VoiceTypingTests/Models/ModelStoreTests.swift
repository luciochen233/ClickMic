import Foundation
import Testing
@testable import VoiceTyping

@Suite(.timeLimit(.minutes(1))) struct ModelStoreTests {
    private let folder: TemporaryFolder
    private let first = Data.noise(40_000, seed: 1)
    private let second = Data.noise(60_000, seed: 2)
    private let pack: ModelPack

    init() throws {
        folder = try TemporaryFolder()
        pack = ModelPack(id: "pack", files: [
            .test("first.bin", first, hosts: ["one.test", "two.test"]),
            .test("second.bin", second, hosts: ["one.test", "two.test"], packed: false),
        ])
    }

    private var directory: URL { folder.url.appendingPathComponent("Models") }

    private func content(_ url: URL) -> Data {
        url.lastPathComponent == "first.bin.gz" ? first.gzipped : second
    }

    private func store(_ transport: any ModelTransport, freeBytes: Int64? = .max) -> ModelStore {
        ModelStore(directory: directory, transport: transport, freeBytes: { _ in freeBytes })
    }

    private var working: StubTransport { StubTransport { url, _ in content(url) } }

    // MARK: Installing

    @Test func aPackIsInstalledCompletely() async throws {
        let store = store(working)
        #expect(await !store.isInstalled(pack))
        #expect(await store.installedBytes(of: pack) == nil)
        try await store.install(pack) { _ in }
        #expect(await store.isInstalled(pack))
        #expect(await store.installedBytes(of: pack) == 100_000)
        #expect(await store.progress(of: pack) == nil)
        #expect(try Data(contentsOf: store.url(of: pack.files[0], in: pack)) == first)
        #expect(try Data(contentsOf: store.url(of: pack.files[1], in: pack)) == second)
        // Nothing unfinished stays behind.
        #expect(try folder.contents == ["Models", "Models/pack", "Models/pack/first.bin", "Models/pack/second.bin"])
    }

    @Test func theFilesAreOrdinaryAndNotInTheBackup() async throws {
        let store = store(working)
        try await store.install(pack) { _ in }
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let mask = umask(0)
        umask(mask)
        for file in pack.files {
            let attributes = try FileManager.default.attributesOfItem(atPath: store.url(of: file, in: pack).path)
            #expect(attributes[.posixPermissions] as? Int == 0o666 & ~Int(mask))
        }
    }

    @Test func aDamagedOrMissingFileLeadsToTheNextSource() async throws {
        let transport = StubTransport { url, _ in
            guard url.host == "one.test" else { return content(url) }
            if url.lastPathComponent == "first.bin.gz" { throw LanguageInstallError.server }
            return Data.noise(60_000, seed: 3)
        }
        let store = store(transport)
        try await store.install(pack) { _ in }
        #expect(await store.isInstalled(pack))
        #expect(transport.requests.map(\.host) == ["one.test", "two.test", "one.test", "two.test"])
    }

    @Test func nothingIsThereIfOneFileCannotBeInstalled() async throws {
        let store = store(StubTransport { url, _ in
            url.lastPathComponent == "first.bin.gz" ? content(url) : Data("wrong".utf8)
        })
        #expect(await installError { try await store.install(pack) { _ in } } == .damaged)
        #expect(await !store.isInstalled(pack))
        #expect(try folder.contents == ["Models"])
    }

    @Test func offlineIsReportedOnlyIfNoServerAnswered() async throws {
        let offline = store(StubTransport { _, _ in throw LanguageInstallError.offline })
        #expect(await installError { try await offline.install(pack) { _ in } } == .offline)
        for broken in ["one.test", "two.test"] {
            let store = store(StubTransport { url, _ in
                throw url.host == broken ? LanguageInstallError.server : .offline
            })
            #expect(await installError { try await store.install(pack) { _ in } } == .server)
        }
    }

    @Test func aServerThatDoesNotAnswerIsAskedLastFromThenOn() async throws {
        let transport = StubTransport { url, _ in
            guard url.host == "two.test" else { throw LanguageInstallError.offline }
            return content(url)
        }
        let store = store(transport)
        try await store.install(pack) { _ in }
        #expect(transport.requests.map(\.host) == ["one.test", "two.test", "two.test"])
    }

    @Test func aFullDiskIsNoticedBeforeTheDownload() async throws {
        let transport = working
        // Only a packed file is there twice for a moment.
        let needed = 100_000 + Int64(first.gzipped.count)
        let full = store(transport, freeBytes: needed - 1)
        #expect(await installError { try await full.install(pack) { _ in } } == .diskFull(neededBytes: needed))
        #expect(transport.requests.isEmpty)
        try await store(transport, freeBytes: needed).install(pack) { _ in }
        // Better to try than to refuse if macOS does not say how much is free.
        try await store(transport, freeBytes: nil).install(pack) { _ in }
    }

    @Test func aDiskThatGetsFullDuringTheDownloadStopsIt() async throws {
        let transport = StubTransport { _, _ in throw LanguageInstallError.diskFull(neededBytes: 1) }
        let store = store(transport)
        #expect(await installError { try await store.install(pack) { _ in } } == .diskFull(neededBytes: 100_000 + Int64(first.gzipped.count)))
        #expect(transport.requests.count == 1)
    }

    @Test func otherErrorsHaveNoNamesOfFolders() {
        let error = LanguageInstallError(CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/Users/test"]))
        #expect(error == .failed("NSCocoaErrorDomain 513"))
        #expect(LanguageInstallError(CocoaError(.fileWriteOutOfSpace), neededBytes: 5) == .diskFull(neededBytes: 5))
        #expect(LanguageInstallError(POSIXError(.ENOSPC), neededBytes: 5) == .diskFull(neededBytes: 5))
        #expect(LanguageInstallError(CancellationError()) == .cancelled)
    }

    // MARK: Progress

    @Test func progressGoesFromZeroToOneAndNeverBack() async throws {
        let store = store(StubTransport { url, progress in
            let data = content(url)
            for part in 1...4 {
                progress(Int64(data.count * part / 4))
                try await Task.sleep(for: .milliseconds(15))
            }
            // The first source has every file wrong, so all of it comes twice.
            return url.host == "one.test" ? Data() : data
        })
        let progress = Recorder<Double>()
        try await store.install(pack) { progress.add($0) }
        let values = progress.values
        #expect(values.first == 0)
        #expect(values.last == 1)
        #expect(values.count(where: { $0 == 1 }) == 1)
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
        #expect(values.contains { $0 > 0.05 && $0 < 0.95 })
    }

    @Test func progressIsNotReportedTooOften() async throws {
        let store = store(StubTransport { url, progress in
            let end = ContinuousClock.now + .milliseconds(150)
            var bytes: Int64 = 0
            while ContinuousClock.now < end {
                bytes += 1
                progress(bytes)
            }
            return content(url)
        })
        let calls = Recorder<Double>()
        let start = ContinuousClock.now
        try await store.install(pack) { calls.add($0) }
        let seconds = Double((ContinuousClock.now - start) / .seconds(1))
        #expect(calls.values.count > 3)
        // One for the start and one for the end on top.
        #expect(Double(calls.values.count) <= seconds * 20 + 3)
    }

    // MARK: Sharing one download

    @Test func twoCallsShareOneDownload() async throws {
        let gate = Gate()
        let transport = StubTransport { url, progress in
            progress(10_000)
            try await gate.pass()
            return content(url)
        }
        let store = store(transport)
        let (one, two) = (Recorder<Double>(), Recorder<Double>())
        async let firstCall: Void = store.install(pack) { one.add($0) }
        #expect(try await eventually { one.values.count == 2 })
        async let secondCall: Void = store.install(pack) { two.add($0) }
        // Who comes later starts where the download is.
        #expect(try await eventually { two.values.count == 1 })
        #expect(two.values == [one.values[1]])
        #expect(await store.progress(of: pack) == two.values[0])
        gate.open()
        _ = try await (firstCall, secondCall)
        #expect(transport.requests.count == 2)
        #expect(one.values.last == 1)
        #expect(two.values.last == 1)
    }

    @Test func oneCallCanBeCancelledWithoutTheOther() async throws {
        let gate = Gate()
        let transport = StubTransport { url, progress in
            try await gate.pass()
            progress(10_000)
            return content(url)
        }
        let store = store(transport)
        let (one, two) = (Recorder<Double>(), Recorder<Double>())
        let leaving = Task { await installError { try await store.install(pack) { one.add($0) } } }
        let staying = Task { await installError { try await store.install(pack) { two.add($0) } } }
        #expect(try await eventually { one.values.count == 1 && two.values.count == 1 && transport.requests.count == 1 })
        leaving.cancel()
        #expect(await leaving.value == .cancelled)
        gate.open()
        #expect(await staying.value == nil)
        #expect(await store.isInstalled(pack))
        #expect(one.values == [0])
        #expect(two.values.last == 1)
    }

    @Test func theDownloadStopsWhenNobodyWantsIt() async throws {
        let stopped = Recorder<Bool>()
        let gate = Gate()
        let transport = StubTransport { url, _ in
            do { try await gate.pass() } catch {
                stopped.add(true)
                throw error
            }
            return content(url)
        }
        let store = store(transport)
        let calls = (0..<2).map { _ in Task { await installError { try await store.install(pack) { _ in } } } }
        #expect(try await eventually { transport.requests.count == 1 })
        for call in calls { call.cancel() }
        for call in calls { #expect(await call.value == .cancelled) }
        #expect(try await eventually { !stopped.values.isEmpty })
        #expect(await store.progress(of: pack) == nil)
        #expect(await !store.isInstalled(pack))
        #expect(try await eventually { (try? folder.contents) == ["Models"] })

        // Asking again starts anew.
        gate.open()
        try await store.install(pack) { _ in }
        #expect(await store.isInstalled(pack))
    }

    @Test func aCancelledTaskDoesNotStartADownload() async {
        let transport = working
        let store = store(transport)
        let call = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await installError { try await store.install(pack) { _ in } }
        }
        #expect(await call.value == .cancelled)
        #expect(transport.requests.isEmpty)
    }

    // MARK: What is on the disk

    @Test func leftOversOfACrashAreRemoved() async throws {
        let leftOver = directory.appendingPathComponent(".unfinished-crash/pack")
        try FileManager.default.createDirectory(at: leftOver, withIntermediateDirectories: true)
        try first.write(to: leftOver.appendingPathComponent("first.bin"))
        // Another process is still busy with this one.
        let running = try WorkFolder(in: directory)
        defer { running.remove() }
        #expect(await !store(working).isInstalled(pack))
        #expect(try folder.contents == ["Models", "Models/" + running.url.lastPathComponent])
    }

    @Test func aDamagedFolderCountsAsNotInstalledAndIsRepaired() async throws {
        let damages: [@Sendable (URL) throws -> Void] = [
            { try FileManager.default.removeItem(at: $0) },
            { try Data("short".utf8).write(to: $0) },
            {
                try FileManager.default.removeItem(at: $0)
                try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: false)
            },
            {
                try FileManager.default.removeItem(at: $0)
                try FileManager.default.createSymbolicLink(at: $0, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
            },
        ]
        let transport = working
        let store = store(transport)
        try await store.install(pack) { _ in }
        for (index, damage) in damages.enumerated() {
            try damage(store.url(of: pack.files[0], in: pack))
            #expect(await !store.isInstalled(pack))
            #expect(await store.installedBytes(of: pack) == nil)
            #expect(await store.missingDownloadBytes(of: pack) == pack.files[0].downloadBytes)
            try await store.install(pack) { _ in }
            #expect(await store.isInstalled(pack))
            // Only the damaged file is downloaded again.
            #expect(transport.requests.count == 3 + index)
        }
        #expect(try folder.contents == ["Models", "Models/pack", "Models/pack/first.bin", "Models/pack/second.bin"])
    }

    @Test func installingAgainFindsWrongContent() async throws {
        let transport = working
        let store = store(transport)
        try await store.install(pack) { _ in }
        try await store.install(pack) { _ in }
        #expect(transport.requests.count == 2)
        let url = store.url(of: pack.files[1], in: pack)
        try Data.noise(second.count, seed: 9).write(to: url)
        try await store.install(pack) { _ in }
        #expect(transport.requests.count == 3)
        #expect(try Data(contentsOf: url) == second)
    }

    @Test func aRemovedPackCanStillBeReadByWhoHasItOpen() async throws {
        let store = store(working)
        try await store.install(pack) { _ in }
        let mapped = try Data(contentsOf: store.url(of: pack.files[1], in: pack), options: .alwaysMapped)
        try await store.remove(pack)
        #expect(await !store.isInstalled(pack))
        #expect(try folder.contents == ["Models"])
        #expect(mapped == second)
        // Removing what is not there is no error.
        try await store.remove(pack)
    }

    @Test func removingStopsTheDownload() async throws {
        let gate = Gate()
        let transport = StubTransport { url, _ in
            try await gate.pass()
            return content(url)
        }
        let store = store(transport)
        let call = Task { await installError { try await store.install(pack) { _ in } } }
        #expect(try await eventually { transport.requests.count == 1 })
        try await store.remove(pack)
        #expect(await call.value == .cancelled)
        #expect(try await eventually { (try? folder.contents) == ["Models"] })
    }

    // MARK: Files from a folder

    @Test func aPackCanComeFromAFolder() async throws {
        let source = try TemporaryFolder()
        try first.gzipped.write(to: source.url.appendingPathComponent("first.bin.gz"))
        let store = store(LocalFolderModelTransport(folder: source.url))
        #expect(await installError { try await store.install(pack) { _ in } } == .server)
        try second.write(to: source.url.appendingPathComponent("second.bin"))
        try await store.install(pack) { _ in }
        #expect(await store.isInstalled(pack))
        // The folder keeps its files.
        #expect(try source.contents == ["first.bin.gz", "second.bin"])
    }

    @Test func aFolderCanHaveUnpackedFiles() async throws {
        let source = try TemporaryFolder()
        try first.write(to: source.url.appendingPathComponent("first.bin"))
        try second.write(to: source.url.appendingPathComponent("real.bin"))
        try FileManager.default.createSymbolicLink(
            at: source.url.appendingPathComponent("second.bin"),
            withDestinationURL: source.url.appendingPathComponent("real.bin"))
        let store = store(LocalFolderModelTransport(folder: source.url))
        try await store.install(pack) { _ in }
        #expect(await store.isInstalled(pack))
    }
}
