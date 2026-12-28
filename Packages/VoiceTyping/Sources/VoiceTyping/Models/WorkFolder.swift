import Foundation

/// A folder for unfinished files. It is locked while it is in use, so that what a crash left behind
/// can be told from the running download of another process.
final class WorkFolder: Sendable {
    private static let prefix = ".unfinished-"
    let url: URL
    private let lock: Int32

    init(in parent: URL) throws {
        url = parent.appendingPathComponent(Self.prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        lock = open(url.path, O_RDONLY | O_CLOEXEC)
        // Some network volumes have no locks. Then nobody can take the folder for a left-over either.
        flock(lock, LOCK_EX | LOCK_NB)
    }

    /// Has to be called once, when the folder is no longer needed.
    func remove() {
        try? FileManager.default.removeItem(at: url)
        close(lock)
    }

    static func removeLeftOvers(in parent: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            let folder = parent.appendingPathComponent(name)
            let lock = open(folder.path, O_RDONLY | O_CLOEXEC)
            guard lock >= 0 else { continue }
            if flock(lock, LOCK_EX | LOCK_NB) == 0 {
                try? FileManager.default.removeItem(at: folder)
            }
            close(lock)
        }
    }
}
