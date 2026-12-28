// ClickMic's speech helper for Qwen3-ASR: sound in, text out. See docs/speech-helper-protocol.md.
//
// One thread reads what ClickMic sends, the main thread recognizes. It has no live mode.
// Recognized text and hot words are never written to standard error.

import Foundation

struct Request {
    var fields: [String: Any]
    var sound: Data

    var op: String { fields["op"] as? String ?? "" }
    var id: Int? { fields["id"] as? Int }
    var model: String { fields["model"] as? String ?? "" }
}

/// Ends the helper with a technical message.
func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("clickmic-qwen3-asr: \(message)\n".utf8))
    exit(2)
}

final class RequestQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var requests: [Request] = []

    func push(_ request: Request) {
        condition.lock()
        requests.append(request)
        condition.signal()
        condition.unlock()
    }

    func next() -> Request {
        condition.lock()
        defer { condition.unlock() }
        while requests.isEmpty { condition.wait() }
        return requests.removeFirst()
    }
}

/// Nil at the end of the input.
func readExactly(_ count: Int) -> Data? {
    var data = Data(count: count)
    var filled = 0
    while filled < count {
        let result = data.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress! + filled, count - filled) }
        if result < 0, errno == EINTR { continue }
        guard result > 0 else { return nil }
        filled += result
    }
    return data
}

func readRequest() -> Request? {
    guard let header = readExactly(8) else { return nil }
    let (jsonLength, soundLength) = header.withUnsafeBytes { bytes in
        (Int(UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self))),
         Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))))
    }
    guard jsonLength <= 1 << 20, soundLength <= 64 << 20 else { stop("a frame is too long") }
    guard let json = jsonLength == 0 ? Data() : readExactly(jsonLength),
          let sound = soundLength == 0 ? Data() : readExactly(soundLength)
    else { return nil }
    let fields = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
    return Request(fields: fields ?? [:], sound: sound)
}

func answer(_ id: Int?, _ fields: [String: Any]) {
    guard let id else { return }
    var line = fields
    line["id"] = id
    guard var data = try? JSONSerialization.data(withJSONObject: line, options: .sortedKeys) else { return }
    data.append(0x0A)
    data.withUnsafeBytes { bytes in
        var sent = 0
        while sent < bytes.count {
            let result = write(STDOUT_FILENO, bytes.baseAddress! + sent, bytes.count - sent)
            if result < 0, errno == EINTR { continue }
            // Nobody reads the answers any more.
            guard result > 0 else { exit(0) }
            sent += result
        }
    }
}

func fail(_ id: Int?, _ error: String, _ message: String = "") {
    answer(id, ["ok": false, "error": error, "message": message])
}

/// A model that is loaded.
struct Model {
    var folder: String
    var context: UnsafeMutablePointer<qwen_ctx_t>
}

let languages = ["en", "de", "es", "fr", "pt", "ja", "ko", "zh-Hans", "zh-Hant"]
let modelFiles = [
    "config": "config.json", "vocab": "vocab.json", "merges": "merges.txt", "weights": "model.safetensors",
]
var models: [String: Model] = [:]

func load(_ request: Request) {
    guard !request.model.isEmpty, let files = request.fields["files"] as? [String: String] else {
        return fail(request.id, "bad_request", "load needs model and files")
    }
    // The runtime finds its files by their names in one folder.
    let folders = Set(modelFiles.map { role, name -> String in
        guard let path = files[role], (path as NSString).lastPathComponent == name else { return "" }
        return (path as NSString).deletingLastPathComponent
    })
    guard folders.count == 1, let folder = folders.first, !folder.isEmpty, folder.utf8.count < 500 else {
        return fail(request.id, "bad_request", "load needs \(modelFiles.keys.sorted()) in one folder")
    }
    if let threads = request.fields["threads"] as? Int { qwen_set_threads(Int32(max(1, min(threads, 16)))) }
    let ready: [String: Any] = ["ok": true, "languages": languages]
    if let model = models[request.model] {
        if model.folder == folder { return answer(request.id, ready) }
        qwen_free(model.context)
        models[request.model] = nil
    }
    guard let context = qwen_load(folder) else { return fail(request.id, "load_failed", "could not read the model") }
    models[request.model] = Model(folder: folder, context: context)
    answer(request.id, ready)
}

func transcribe(_ request: Request) {
    guard let model = models[request.model] else { return fail(request.id, "unknown_model") }
    guard let language = request.fields["language"] as? String, languages.contains(language) else {
        return fail(request.id, "unknown_language")
    }
    var samples: [Float] = request.sound.withUnsafeBytes { bytes in
        (0..<bytes.count / 2).map {
            Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_768
        }
    }
    guard !samples.isEmpty else { return answer(request.id, ["ok": true, "text": "", "endsSentence": NSNull()]) }
    let length = samples.count
    // The model wants at least half a second.
    if samples.count < 8_000 { samples += Array(repeating: 0, count: 8_000 - samples.count) }

    // The language is not forced. With a fixed language the model writes a word into every silence,
    // and it translates single words. It recognizes the language well by itself.
    func recognize(_ words: [String]) -> String? {
        guard qwen_set_prompt(model.context, prompt(from: words)) == 0,
              let result = qwen_transcribe_audio(model.context, samples, Int32(samples.count)) else { return nil }
        defer { free(result) }
        return String(cString: result).replacingOccurrences(of: "\u{FFFD}", with: "")
    }
    let words = request.fields["hotWords"] as? [String] ?? []
    guard var text = recognize(words) else { return fail(request.id, "failed", "recognition") }
    // A short "hm" can make the model repeat its list of words, as if somebody had read it out. Nobody says a word in
    // less than half a second on average. Longer sound stays as it is, because somebody can really say these words.
    let repeated = numberOfWords(from: words, inOnlyThese: text)
    if repeated > 0, length < repeated * 8_000 {
        guard let plain = recognize([]) else { return fail(request.id, "failed", "recognition") }
        if repeated > 1 || plain.isEmpty { text = plain }
    }
    // The language only says how to write Chinese. Japanese shares characters with it and has to stay as it is.
    let isJapanese = text.unicodeScalars.contains { (0x3041...0x30FF).contains($0.value) && $0.properties.isAlphabetic }
    if language == "zh-Hant", !isJapanese {
        text = text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
    }
    answer(request.id, ["ok": true, "text": text, "endsSentence": NSNull()])
}

/// How many of the words the text has, if it has nothing else. Otherwise 0.
func numberOfWords(from words: [String], inOnlyThese text: String) -> Int {
    var rest = text, count = 0
    for word in words.sorted(by: { $0.count > $1.count }) where !word.isEmpty {
        while let range = rest.range(of: word, options: [.caseInsensitive, .widthInsensitive]) {
            rest.replaceSubrange(range, with: " ")
            count += 1
        }
    }
    return rest.contains { $0.isLetter || $0.isNumber } ? 0 : count
}

/// The model does not find a word in a much longer list, and every word costs time. The newest words come first.
let longestPrompt = 550

func prompt(from words: [String]) -> String {
    var prompt = ""
    for word in words where !word.isEmpty {
        guard prompt.count + word.count <= longestPrompt else { break }
        prompt += prompt.isEmpty ? word : ", \(word)"
    }
    return prompt
}

let queue = RequestQueue()
Thread.detachNewThread {
    while let request = readRequest() { queue.push(request) }
    // ClickMic is gone, and nobody needs the waiting work.
    exit(0)
}

while true {
    let request = queue.next()
    autoreleasepool {
        switch request.op {
        case "hello":
            answer(request.id, ["ok": true, "protocol": 1, "engine": "qwen3-asr", "version": "0.6B"])
        case "load":
            load(request)
        case "unload":
            if let model = models.removeValue(forKey: request.model) { qwen_free(model.context) }
            answer(request.id, ["ok": true])
        case "transcribe":
            transcribe(request)
        case "":
            fail(request.id, "bad_request", "no op")
        default:
            fail(request.id, "unknown_op")
        }
    }
}
