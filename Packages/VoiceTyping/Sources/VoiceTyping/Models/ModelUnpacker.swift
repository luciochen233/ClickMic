import CryptoKit
import Foundation
import zlib

/// Unpacks and checks files piece by piece, so that a model is never in memory as a whole.
enum ModelUnpacker {
    fileprivate static let pieceSize = 1 << 18

    /// Writes the unpacked file and throws `damaged` if it is not the expected one.
    /// A file that is not packed is taken as it is: the checksum decides.
    static func unpack(_ packed: URL, as file: ModelFile, to target: URL) throws {
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var hash = SHA256()
        var bytes: Int64 = 0
        func write(_ piece: UnsafeRawBufferPointer) throws {
            bytes += Int64(piece.count)
            // Checked before writing: a small download can unpack to more than fits on the disk.
            guard bytes <= file.bytes else { throw LanguageInstallError.damaged }
            hash.update(bufferPointer: piece)
            try output.write(contentsOf: piece)
        }

        var gunzip: Gunzip?
        var isFirst = true
        try forEachPiece(of: packed) { piece in
            if isFirst {
                isFirst = false
                if file.compression == .gzip, piece.starts(with: [0x1F, 0x8B]) { gunzip = try Gunzip() }
            }
            if let gunzip {
                try gunzip.unpack(piece, write)
            } else {
                try piece.withUnsafeBytes(write)
            }
        }
        guard gunzip?.isAtEnd ?? true, bytes == file.bytes, hash.finalize().hex == file.sha256 else {
            throw LanguageInstallError.damaged
        }
        // Otherwise a power failure could leave a file with the right size and the wrong content.
        try output.synchronize()
    }

    /// For a file that is not packed: throws `damaged` if it is not the expected one.
    static func check(_ url: URL, as file: ModelFile) throws {
        let output = try FileHandle(forUpdating: url)
        defer { try? output.close() }
        guard try output.seekToEnd() == UInt64(file.bytes), try isIntact(url, file) else { throw LanguageInstallError.damaged }
        try output.synchronize()
    }

    /// True if the unpacked file on disk is exactly the expected one.
    static func isIntact(_ url: URL, _ file: ModelFile) throws -> Bool {
        var hash = SHA256()
        try forEachPiece(of: url) { hash.update(data: $0) }
        return hash.finalize().hex == file.sha256
    }

    private static func forEachPiece(of url: URL, _ body: (Data) throws -> Void) throws {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var isDone = false
        while !isDone {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let piece = try input.read(upToCount: pieceSize), !piece.isEmpty else { return isDone = true }
                try body(piece)
            }
        }
    }
}

private final class Gunzip {
    // zlib keeps a pointer to the stream, so it must not move.
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private let output = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: ModelUnpacker.pieceSize)
    /// True if everything so far was complete, with a correct trailer.
    private(set) var isAtEnd = false

    init() throws {
        stream.initialize(to: z_stream())
        // With 16 added, zlib reads the gzip header and checks the trailer.
        guard inflateInit2_(stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw POSIXError(.ENOMEM)
        }
    }

    deinit {
        inflateEnd(stream)
        stream.deallocate()
        output.deallocate()
    }

    func unpack(_ piece: Data, _ write: (UnsafeRawBufferPointer) throws -> Void) throws {
        try piece.withUnsafeBytes { input in
            stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.pointee.avail_in = UInt32(input.count)
            repeat {
                // A gzip file can have several parts, one after the other.
                if isAtEnd { inflateReset(stream) }
                stream.pointee.next_out = output.baseAddress
                stream.pointee.avail_out = UInt32(output.count)
                let status = inflate(stream, Z_NO_FLUSH)
                guard [Z_OK, Z_STREAM_END, Z_BUF_ERROR].contains(status) else { throw LanguageInstallError.damaged }
                isAtEnd = status == Z_STREAM_END
                let count = output.count - Int(stream.pointee.avail_out)
                try write(UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(output)[..<count]))
            } while stream.pointee.avail_in > 0 || (stream.pointee.avail_out == 0 && !isAtEnd)
        }
    }
}

private extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
