import CryptoKit
import Foundation
import zlib
@testable import VoiceTyping

/// A folder that is gone after the test.
final class TemporaryFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceTypingTests-" + UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    /// Everything in it, also hidden files.
    var contents: [String] {
        get throws { try FileManager.default.subpathsOfDirectory(atPath: url.path).sorted() }
    }
}

/// Answers from memory. The handler gets the address and can report progress.
final class StubTransport: ModelTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URL, @Sendable (Int64) -> Void) async throws -> Data
    private let lock = NSLock()
    private var log: [URL] = []
    private let handler: Handler

    init(_ handler: @escaping Handler) { self.handler = handler }

    var requests: [URL] { lock.withLock { log } }

    func download(_ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        lock.withLock { log.append(url) }
        let data = try await handler(url, progress)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        return file
    }
}

/// Collects what is reported from any thread.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Value] = []
    var values: [Value] { lock.withLock { log } }
    func add(_ value: Value) { lock.withLock { log.append(value) } }
}

/// Holds everyone who passes until it is opened. Lets go at once when the task is cancelled.
final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    init() { (stream, continuation) = AsyncStream.makeStream() }
    func open() { continuation.finish() }
    func pass() async throws {
        for await _ in stream {}
        try Task.checkCancellation()
    }
}

/// Waits until something that happens in another task is true.
func eventually(_ condition: @Sendable () async -> Bool) async throws -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        try await Task.sleep(for: .milliseconds(4))
    }
    return false
}

extension Data {
    /// Does not repeat itself, so packing it does not make it much smaller.
    static func noise(_ count: Int, seed: UInt64 = 1) -> Data {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        return Data((0..<count).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt8(truncatingIfNeeded: state)
        })
    }

    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }

    var gzipped: Data {
        var stream = z_stream()
        return withUnsafeMutablePointer(to: &stream) { stream in
            deflateInit2_(stream, 6, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                          Int32(MemoryLayout<z_stream>.size))
            defer { deflateEnd(stream) }
            var output = Data(count: Int(deflateBound(stream, UInt(count))) + 32)
            let capacity = output.count
            withUnsafeBytes { input in
                output.withUnsafeMutableBytes { output in
                    stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                    stream.pointee.avail_in = UInt32(count)
                    stream.pointee.next_out = output.bindMemory(to: UInt8.self).baseAddress
                    stream.pointee.avail_out = UInt32(capacity)
                    _ = deflate(stream, Z_FINISH)
                }
            }
            return output.prefix(capacity - Int(stream.pointee.avail_out))
        }
    }
}

extension ModelFile {
    /// A file with this content, at https://<host>/<name>.gz for every host.
    static func test(_ name: String, _ content: Data, hosts: [String] = ["one.test"], packed: Bool = true) -> ModelFile {
        ModelFile(
            name: name, sources: hosts.map { URL(string: "https://\($0)/\(name)" + (packed ? ".gz" : ""))! },
            compression: packed ? .gzip : .none,
            downloadBytes: Int64(packed ? content.gzipped.count : content.count),
            bytes: Int64(content.count), sha256: content.sha256
        )
    }
}

/// The error of an install, or nil if it worked.
func installError(_ body: () async throws -> Void) async -> LanguageInstallError? {
    do {
        try await body()
        return nil
    } catch {
        return error as? LanguageInstallError ?? .failed("not a LanguageInstallError: \(type(of: error))")
    }
}
