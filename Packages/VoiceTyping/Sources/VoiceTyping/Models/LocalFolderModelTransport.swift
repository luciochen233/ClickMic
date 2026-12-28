import Foundation

/// Takes models from a folder instead of the internet, for tests and for a Mac without a connection.
///
/// It looks for the name at the end of the address. A file that ends in `.gz` can also be there unpacked, without `.gz`.
public struct LocalFolderModelTransport: ModelTransport {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public func download(
        _ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> URL {
        var names = [url.lastPathComponent]
        if url.pathExtension == "gz" { names.append(url.deletingPathExtension().lastPathComponent) }
        let files = names.map { folder.appendingPathComponent($0).resolvingSymlinksInPath() }
        guard let file = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw LanguageInstallError.server
        }
        // The caller moves or deletes what it gets, so it gets a copy. On APFS this takes no time and no space.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: file, to: copy)
        } catch {
            throw LanguageInstallError(error, neededBytes: expectedBytes)
        }
        progress(expectedBytes)
        return copy
    }
}
