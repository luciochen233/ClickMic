// What ClickMic's speech helpers in Swift share: the frames and answers of docs/speech-helper-protocol.md, the sound
// and how Chinese is written. Each helper is this file and its own main.swift.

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
    FileHandle.standardError.write(Data("\(ProcessInfo.processInfo.processName): \(message)\n".utf8))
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

/// The codes of the languages that these helpers answer to.
let languages = ["en", "de", "es", "fr", "pt", "ja", "ko", "zh-Hans", "zh-Hant"]

/// Handles one request after the other until ClickMic closes the input.
func serve(_ handle: (Request) -> Void) -> Never {
    let queue = RequestQueue()
    Thread.detachNewThread {
        while let request = readRequest() { queue.push(request) }
        // ClickMic is gone, and nobody needs the waiting work.
        exit(0)
    }
    while true {
        let request = queue.next()
        autoreleasepool { handle(request) }
    }
}

/// The sound as numbers from -1 to 1.
func samples(of sound: Data) -> [Float] {
    sound.withUnsafeBytes { bytes in
        (0..<bytes.count / 2).map {
            Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_768
        }
    }
}

/// The language only says how to write Chinese. Japanese shares characters with it and has to stay as it is.
func writingChinese(_ text: String, as language: String) -> String {
    let isJapanese = text.unicodeScalars.contains { (0x3041...0x30FF).contains($0.value) && $0.properties.isAlphabetic }
    guard language == "zh-Hant", !isJapanese else { return text }
    return text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
}
