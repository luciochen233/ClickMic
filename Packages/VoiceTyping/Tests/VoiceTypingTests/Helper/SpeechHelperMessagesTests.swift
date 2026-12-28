import Foundation
import Testing
@testable import VoiceTyping

@Suite struct SpeechHelperMessagesTests {
    @Test func aFrameHasBothLengthsTheRequestAndTheSound() throws {
        let request = SpeechHelperRequest(.liveAudio, session: 7)
        let frame = [UInt8](try request.frame(with: SpeechAudio(samples: [1, -2])))
        let json = [UInt8](frame[8..<(frame.count - 4)])
        #expect(Array(frame[..<8]) == [UInt8(json.count), 0, 0, 0, 4, 0, 0, 0])
        #expect(Array(frame.suffix(4)) == [1, 0, 0xFE, 0xFF])
        let fields = try #require(try JSONSerialization.jsonObject(with: Data(json)) as? [String: Any])
        #expect(fields as NSDictionary == ["op": "live.audio", "session": 7])
    }

    @Test func aRequestThatWouldEndTheHelperIsRefused() {
        let words = [String(repeating: "x", count: SpeechHelperRequest.longestJSON)]
        #expect(throws: SpeechEngineError.self) {
            try SpeechHelperRequest(.transcribe, hotWords: words).frame(with: nil)
        }
        let sound = SpeechAudio(samples: Array(repeating: 0, count: SpeechHelperRequest.longestSound / 2 + 1))
        #expect(throws: SpeechEngineError.self) { try SpeechHelperRequest(.transcribe).frame(with: sound) }
    }

    @Test(arguments: [1, 2, 3, 5, 100]) func linesArriveInAnyPieces(size: Int) {
        var splitter = LineSplitter(longestLine: 20)
        let bytes = Data("one\n\ntwo ü\nthis line is much too long to be kept\nthree\nfou".utf8)
        var lines: [String] = []
        for start in stride(from: 0, to: bytes.count, by: size) {
            let piece = bytes[start..<min(start + size, bytes.count)]
            lines += splitter.add(piece).map { String(decoding: $0, as: UTF8.self) }
        }
        #expect(lines == ["one", "", "two ü", "three"])
        #expect(splitter.add(Data("r\n".utf8)) == [Data("four".utf8)])
    }
}
