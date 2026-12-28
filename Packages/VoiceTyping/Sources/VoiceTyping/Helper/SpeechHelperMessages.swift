import Foundation

/// A request to a speech helper, see docs/speech-helper-protocol.md. Fields without a value are left out.
package struct SpeechHelperRequest: Encodable, Sendable {
    package enum Operation: String, Encodable, Sendable {
        case hello, load, unload, detect, transcribe
        case liveStart = "live.start"
        case liveAudio = "live.audio"
        case liveFinish = "live.finish"
        case liveCancel = "live.cancel"
    }

    var op: Operation
    var id: Int?
    var model: String?
    var files: [String: String]?
    var threads: Int?
    var candidates: [String]?
    var language: String?
    var hotWords: [String]?
    var session: Int?

    package init(
        _ op: Operation, model: String? = nil, files: [String: String]? = nil, threads: Int? = nil,
        candidates: [String]? = nil, language: String? = nil, hotWords: [String]? = nil, session: Int? = nil
    ) {
        self.op = op
        self.model = model
        self.files = files
        self.threads = threads
        self.candidates = candidates
        self.language = language
        self.hotWords = hotWords
        self.session = session
    }

    static let longestJSON = 1 << 20
    static let longestSound = 64 << 20

    /// The bytes that go to the helper: two lengths, the JSON and the sound.
    func frame(with audio: SpeechAudio?) throws(SpeechEngineError) -> Data {
        let samples = audio?.samples ?? []
        let soundBytes = samples.count * MemoryLayout<Int16>.size
        // The helper ends itself if a frame is too long.
        guard let json = try? JSONEncoder().encode(self), json.count <= Self.longestJSON,
              soundBytes <= Self.longestSound
        else { throw .failed("The request is too long for the speech helper.") }

        var frame = Data(capacity: 8 + json.count + soundBytes)
        for length in [json.count, soundBytes] {
            withUnsafeBytes(of: UInt32(length).littleEndian) { frame.append(contentsOf: $0) }
        }
        frame.append(json)
        // Every Mac stores numbers in little endian.
        samples.withUnsafeBytes { frame.append(contentsOf: $0) }
        return frame
    }
}

/// One line from a speech helper: an answer or an event.
package struct SpeechHelperLine: Decodable, Sendable {
    package var id: Int?
    package var ok: Bool?
    package var error: String?
    package var message: String?

    package var `protocol`: Int?
    package var engine: String?
    package var version: String?
    package var text: String?
    package var endsSentence: Bool?
    package var language: String?

    package var event: String?
    package var session: Int?
    package var settled: String?
    package var open: String?

    /// For the log.
    var failure: SpeechEngineError {
        .failed([error ?? "failed", message ?? ""].filter { !$0.isEmpty }.joined(separator: ": "))
    }
}

/// Puts lines together that arrive in pieces.
struct LineSplitter {
    private var rest = Data()
    private var isSkipping = false
    private let longestLine: Int

    /// A longer line is left out, so that a broken helper cannot fill the memory.
    init(longestLine: Int) { self.longestLine = longestLine }

    mutating func add(_ piece: Data) -> [Data] {
        var lines: [Data] = []
        var remaining = piece[...]
        while let end = remaining.firstIndex(of: UInt8(ascii: "\n")) {
            keep(remaining[..<end])
            if !isSkipping { lines.append(rest) }
            rest = Data()
            isSkipping = false
            remaining = remaining[(end + 1)...]
        }
        keep(remaining)
        return lines
    }

    private mutating func keep(_ part: Data) {
        if isSkipping { return }
        rest.append(part)
        if rest.count > longestLine {
            rest = Data()
            isSkipping = true
        }
    }
}
