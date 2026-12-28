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
    func download(_ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL
}

/// Keeps downloaded models in a folder. A pack is either complete and checked, or not there.
public actor ModelStore {
    public nonisolated let directory: URL
    public init(directory: URL, transport: any ModelTransport) {
        self.directory = directory
    }

    public nonisolated func url(of file: ModelFile, in pack: ModelPack) -> URL {
        directory.appendingPathComponent(pack.id, isDirectory: true).appendingPathComponent(file.name)
    }
    public func isInstalled(_ pack: ModelPack) -> Bool { false }
    /// From 0 to 1 while the pack is being downloaded.
    public func progress(of pack: ModelPack) -> Double? { nil }
    public func installedBytes(of pack: ModelPack) -> Int64? { nil }
    public func install(_ pack: ModelPack, progress: @escaping @Sendable (Double) -> Void) async throws {}
    public func remove(_ pack: ModelPack) throws {}
}
