import Foundation
import Testing
@testable import VoiceTyping

@Suite struct ModelUnpackerTests {
    private let folder: TemporaryFolder
    private let content = Data.noise(700_000)

    init() throws { folder = try TemporaryFolder() }

    /// The file that comes out, or nil if it was refused as damaged.
    private func unpack(_ packed: Data, as file: ModelFile? = nil) throws -> Data? {
        let source = folder.url.appendingPathComponent("packed")
        let target = folder.url.appendingPathComponent("unpacked")
        try packed.write(to: source)
        let file = file ?? .test("model", content)
        do {
            try ModelUnpacker.unpack(source, as: file, to: target)
        } catch LanguageInstallError.damaged {
            // What was written until then must not be more than the file may have.
            let size = try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64
            #expect(try #require(size) <= file.bytes)
            return nil
        }
        return try Data(contentsOf: target)
    }

    @Test func aPackedFileIsUnpacked() throws {
        #expect(try unpack(content.gzipped) == content)
    }

    @Test func aFileThatIsNotPackedIsCopied() throws {
        #expect(try unpack(content, as: .test("model", content, packed: false)) == content)
        #expect(try unpack(content) == content)
    }

    @Test func aHeaderWithANameIsSkipped() throws {
        var packed = content.gzipped
        packed[3] = 0x08
        packed.insert(contentsOf: Data("model.bin\0".utf8), at: 10)
        #expect(try unpack(packed) == content)
    }

    @Test func aFileInSeveralPartsIsPutTogether() throws {
        let middle = 300_000
        #expect(try unpack(content.prefix(middle).gzipped + Data().gzipped + Data(content.dropFirst(middle)).gzipped) == content)
    }

    @Test func aFileThatIsMuchSmallerWhenPackedIsUnpacked() throws {
        let zeros = Data(count: 5_000_000)
        #expect(try unpack(zeros.gzipped, as: .test("model", zeros)) == zeros)
    }

    @Test(arguments: [1, 7, 8, 9, 20, 100_000])
    func aFileThatEndsTooEarlyIsRefused(missing: Int) throws {
        #expect(try unpack(content.gzipped.dropLast(missing)) == nil)
    }

    @Test func aBrokenTrailerIsRefused() throws {
        for position in 1...8 {
            var packed = content.gzipped
            packed[packed.count - position] ^= 1
            #expect(try unpack(packed) == nil)
        }
    }

    @Test func somethingAfterTheEndIsRefused() throws {
        #expect(try unpack(content.gzipped + Data("more".utf8)) == nil)
    }

    @Test func otherContentIsRefused() throws {
        #expect(try unpack(Data.noise(700_000, seed: 2).gzipped) == nil)
        #expect(try unpack(Data()) == nil)
        #expect(try unpack(Data("<html>Not found</html>".utf8)) == nil)
    }

    @Test func aSmallDownloadCannotFillTheDisk() throws {
        let bomb = Data(count: 50_000_000).gzipped
        #expect(bomb.count < 100_000)
        #expect(try unpack(bomb) == nil)
        // The same without packing.
        #expect(try unpack(Data(count: 5_000_000), as: .test("model", content, packed: false)) == nil)
    }
}
