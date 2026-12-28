import Foundation

/// One file of a model, pinned to exactly one content.
public struct ModelFile: Hashable, Sendable {
    public enum Compression: String, Sendable { case none, gzip }
    /// The name on disk, after unpacking.
    public var name: String
    /// Places to download it from, tried in this order.
    public var sources: [URL]
    public var compression: Compression
    /// The size of the download, to show progress. A mirror can have packed the same file a little differently.
    public var downloadBytes: Int64
    /// The unpacked file. These two decide whether a download is the right one.
    public var bytes: Int64
    public var sha256: String
    public init(
        name: String, sources: [URL], compression: Compression, downloadBytes: Int64, bytes: Int64, sha256: String
    ) {
        self.name = name
        self.sources = sources
        self.compression = compression
        self.downloadBytes = downloadBytes
        self.bytes = bytes
        self.sha256 = sha256
    }
}

/// Files that are downloaded and removed together.
public struct ModelPack: Hashable, Identifiable, Sendable {
    /// Also the name of its folder.
    public var id: String
    public var files: [ModelFile]
    public init(id: String, files: [ModelFile]) {
        self.id = id
        self.files = files
    }
    public var downloadBytes: Int64 { files.reduce(0) { $0 + $1.downloadBytes } }
}

/// Fetches one file. Tests use their own.
public protocol ModelTransport: Sendable {
    /// Downloads to a temporary file that the caller moves or deletes. Throws a `LanguageInstallError`.
    /// `progress` gets the bytes so far. They start again if the download does.
    func download(_ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL
}

/// Keeps downloaded models in a folder. A pack is either complete and checked, or not there.
public actor ModelStore {
    /// One running download and everyone who waits for it.
    private final class Download {
        let id = UUID()
        let meter = ProgressMeter()
        var task: Task<Void, Never>?
        var waiting: [UUID: CheckedContinuation<Void, any Error>] = [:]
    }

    public nonisolated let directory: URL
    private let transport: any ModelTransport
    private let freeBytes: @Sendable (URL) -> Int64?
    private var downloads: [ModelPack.ID: Download] = [:]
    /// Servers that did not answer the last time. They are asked last, so that nobody waits for them again and again.
    private var silentHosts: Set<String> = []
    private var hasRemovedLeftOvers = false

    public init(directory: URL, transport: any ModelTransport) {
        self.init(directory: directory, transport: transport, freeBytes: Self.freeBytes)
    }

    init(directory: URL, transport: any ModelTransport, freeBytes: @escaping @Sendable (URL) -> Int64?) {
        self.directory = directory
        self.transport = transport
        self.freeBytes = freeBytes
    }

    public nonisolated func url(of file: ModelFile, in pack: ModelPack) -> URL {
        folder(of: pack).appendingPathComponent(file.name)
    }

    /// Looks at names and sizes only, so it can be called all the time. `install` compares the checksums.
    public func isInstalled(_ pack: ModelPack) -> Bool {
        removeLeftOvers()
        return pack.files.allSatisfy { isInPlace($0, of: pack) }
    }

    /// From 0 to 1 while the pack is being downloaded.
    public func progress(of pack: ModelPack) -> Double? { downloads[pack.id]?.meter.value }

    public func installedBytes(of pack: ModelPack) -> Int64? {
        isInstalled(pack) ? pack.files.reduce(0) { $0 + $1.bytes } : nil
    }

    /// The size of the files that are not there yet.
    func missingDownloadBytes(of pack: ModelPack) -> Int64 {
        pack.files.filter { !isInPlace($0, of: pack) }.reduce(0) { $0 + $1.downloadBytes }
    }

    /// Returns when the pack is complete and checked. A pack that is there already is checked too, and repaired if it is
    /// damaged. Several calls share one download, which stops when all of them are cancelled.
    /// `progress` never goes back and is not called again after this returns. Throws a `LanguageInstallError`.
    public func install(_ pack: ModelPack, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !Task.isCancelled else { throw LanguageInstallError.cancelled }
        let caller = UUID()
        let download = downloads[pack.id] ?? start(pack)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.waiting[caller] = continuation
                download.meter.add(progress, as: caller)
            }
        } onCancel: {
            Task { await self.leave(pack.id, caller) }
        }
    }

    /// Also stops a running download. A program that has opened the files can go on using them.
    public func remove(_ pack: ModelPack) throws {
        if let download = downloads.removeValue(forKey: pack.id) {
            download.task?.cancel()
            finish(download, with: .failure(LanguageInstallError.cancelled))
        }
        do {
            try FileManager.default.removeItem(at: folder(of: pack))
        } catch CocoaError.fileNoSuchFile {
            // Already gone.
        } catch {
            throw LanguageInstallError(error)
        }
    }

    // MARK: One download

    private func start(_ pack: ModelPack) -> Download {
        let download = Download()
        let (id, meter) = (download.id, download.meter)
        downloads[pack.id] = download
        download.task = Task {
            let result: Result<Void, any Error>
            do {
                try await run(pack, id, meter)
                result = .success(())
            } catch {
                result = .failure(LanguageInstallError(error, neededBytes: Self.neededBytes(for: pack.files)))
            }
            // Nobody waits any more if the download was stopped, and a new one may have taken its place.
            if downloads[pack.id]?.id == id, let download = downloads.removeValue(forKey: pack.id) {
                finish(download, with: result)
            }
        }
        return download
    }

    private func finish(_ download: Download, with result: Result<Void, any Error>) {
        if case .success = result { download.meter.update(1) }
        for (caller, continuation) in download.waiting {
            download.meter.remove(caller)
            continuation.resume(with: result)
        }
        download.waiting = [:]
    }

    private func leave(_ id: ModelPack.ID, _ caller: UUID) {
        guard let download = downloads[id], let continuation = download.waiting.removeValue(forKey: caller) else { return }
        download.meter.remove(caller)
        if download.waiting.isEmpty {
            download.task?.cancel()
            downloads[id] = nil
        }
        continuation.resume(throwing: LanguageInstallError.cancelled)
    }

    private func run(_ pack: ModelPack, _ id: UUID, _ meter: ProgressMeter) async throws {
        removeLeftOvers()
        try createDirectory()
        let work = try WorkFolder(in: directory)
        defer { work.remove() }
        guard let finished = try await fetch(pack, in: work, meter) else { return }
        // From here to the end nothing else runs in the store.
        guard downloads[pack.id]?.id == id else { throw LanguageInstallError.cancelled }
        let target = folder(of: pack)
        // A damaged or older pack has to go first. This fails if there is none.
        try? FileManager.default.moveItem(at: target, to: work.url.appendingPathComponent("old"))
        try FileManager.default.moveItem(at: finished, to: target)
    }

    /// The folder with all files of the pack, or nil if the installed pack is complete and undamaged.
    @concurrent private nonisolated func fetch(
        _ pack: ModelPack, in work: WorkFolder, _ meter: ProgressMeter
    ) async throws -> URL? {
        var missing = pack.files
        for file in pack.files where isInPlace(file, of: pack) {
            // A file that cannot be read is as bad as a damaged one.
            let isIntact = (try? ModelUnpacker.isIntact(url(of: file, in: pack), file)) ?? false
            if isIntact { missing.removeAll { $0 == file } }
        }
        try Task.checkCancellation()
        guard !missing.isEmpty else { return nil }

        let needed = Self.neededBytes(for: missing)
        if let free = freeBytes(directory), free < needed { throw LanguageInstallError.diskFull(neededBytes: needed) }

        let finished = work.url.appendingPathComponent("pack", isDirectory: true)
        try FileManager.default.createDirectory(at: finished, withIntermediateDirectories: false)
        for file in pack.files where !missing.contains(file) {
            try FileManager.default.copyItem(at: url(of: file, in: pack), to: finished.appendingPathComponent(file.name))
        }
        let total = missing.reduce(0) { $0 + $1.downloadBytes }
        var done: Int64 = 0
        for file in missing {
            let before = done
            do {
                try await download(file, to: finished.appendingPathComponent(file.name), in: work) { bytes in
                    // The last hundredth is for the checksum. Only a finished pack reports 1.
                    meter.update(min(Double(before + min(bytes, file.downloadBytes)) / Double(max(total, 1)), 0.99))
                }
            } catch LanguageInstallError.diskFull {
                throw LanguageInstallError.diskFull(neededBytes: needed)
            }
            done += file.downloadBytes
        }
        return finished
    }

    /// Tries one source after the other until one has the right file.
    private nonisolated func download(
        _ file: ModelFile, to target: URL, in work: WorkFolder, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var failure: LanguageInstallError?
        for source in await inOrder(file.sources) {
            do {
                try Task.checkCancellation()
                let temporary = try await transport.download(source, expectedBytes: file.downloadBytes, progress: progress)
                let packed = work.url.appendingPathComponent("download")
                defer { try? FileManager.default.removeItem(at: packed) }
                do {
                    try FileManager.default.moveItem(at: temporary, to: packed)
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    throw error
                }
                await remember(source, isSilent: false)
                if file.compression == .none {
                    try ModelUnpacker.check(packed, as: file)
                    try FileManager.default.moveItem(at: packed, to: target)
                } else {
                    try ModelUnpacker.unpack(packed, as: file, to: target)
                }
                return
            } catch {
                try Task.checkCancellation()
                let error = LanguageInstallError(error)
                switch error {
                case .cancelled, .diskFull:
                    throw error
                case .offline:
                    await remember(source, isSilent: true)
                    // Being offline explains it only if no other source answered.
                    failure = failure ?? error
                default:
                    failure = error
                }
            }
        }
        throw failure ?? .server
    }

    private func inOrder(_ sources: [URL]) -> [URL] {
        func isSilent(_ source: URL) -> Bool { source.host.map(silentHosts.contains) ?? false }
        return sources.filter { !isSilent($0) } + sources.filter(isSilent)
    }

    private func remember(_ source: URL, isSilent: Bool) {
        guard let host = source.host else { return }
        if isSilent { silentHosts.insert(host) } else { silentHosts.remove(host) }
    }

    // MARK: Files

    private nonisolated func folder(of pack: ModelPack) -> URL {
        directory.appendingPathComponent(pack.id, isDirectory: true)
    }

    private nonisolated func isInPlace(_ file: ModelFile, of pack: ModelPack) -> Bool {
        var info = stat()
        return lstat(url(of: file, in: pack).path, &info) == 0
            && info.st_mode & S_IFMT == S_IFREG && info.st_size == file.bytes
    }

    private func createDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The models can be downloaded again at any time.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = directory
        try? folder.setResourceValues(values)
    }

    /// Once is enough: this process cleans up behind itself.
    private func removeLeftOvers() {
        guard !hasRemovedLeftOvers else { return }
        hasRemovedLeftOvers = true
        WorkFolder.removeLeftOvers(in: directory)
    }

    /// All unpacked files, and one packed download at a time next to them.
    private static func neededBytes(for files: [ModelFile]) -> Int64 {
        files.reduce(0) { $0 + $1.bytes } + (files.filter { $0.compression != .none }.map(\.downloadBytes).max() ?? 0)
    }

    private static let freeBytes: @Sendable (URL) -> Int64? = { directory in
        let values = try? directory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // The first one also counts what macOS can clear away, but it is 0 on some external disks.
        return [values?.volumeAvailableCapacityForImportantUsage, values?.volumeAvailableCapacity.map(Int64.init)]
            .compactMap { $0 }.max()
    }
}

extension LanguageInstallError {
    /// Only codes go into the message: the texts of file errors have the names of folders in them.
    init(_ error: any Error, neededBytes: Int64 = 0) {
        if let error = error as? LanguageInstallError {
            self = error
        } else if error is CancellationError {
            self = .cancelled
        } else {
            let error = error as NSError
            let isDiskFull = ([error] + error.underlyingErrors.map { $0 as NSError }).contains {
                ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
                    || ($0.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32($0.code)))
            }
            self = isDiskFull ? .diskFull(neededBytes: neededBytes) : .failed("\(error.domain) \(error.code)")
        }
    }
}
