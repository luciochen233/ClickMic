import Darwin
import Foundation
import os
import VoiceTyping

// Speaks docs/speech-helper-protocol.md for the tests, without recognizing anything.
//
// Arguments: `--crash-on <op>`, `--hang-on <op>`, `--protocol <number>`, `--deaf` to close its input after the first
// request, and `--app`, which makes it an app that starts a helper of its own.
// Hot words are orders for one request or one live session: crash, hang, slow, fail, garbage, split, mute,
// leave-open, live-error.
@main
enum FakeSpeechHelper {
    static func main() async {
        // Nothing is left over if a test run is stopped.
        alarm(60)
        let arguments = CommandLine.arguments
        if arguments.contains("--app") { return await runApp() }
        func value(of name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        var helper = Helper(
            crashOn: value(of: "--crash-on"), hangOn: value(of: "--hang-on"),
            protocolVersion: value(of: "--protocol").flatMap { Int($0) } ?? 1,
            isDeaf: arguments.contains("--deaf"))
        helper.run()
    }

    /// Says which process its helper has, and stays until it is killed.
    private static func runApp() async {
        let helper = SpeechHelperProcess(program: URL(fileURLWithPath: CommandLine.arguments[0])) { _ in }
        guard let connection = try? await helper.connection() else { exit(1) }
        writeAll(Data("\(connection.processID)\n".utf8))
        while true { pause() }
    }
}

/// What the fake knows, given back as the recognized text.
private struct Report: Encodable {
    var pid = getpid()
    var threads: Int?
    var language: String?
    var hotWords: [String]
    var samples: [Int16]
    /// Every `load` and `unload` since the start.
    var history: [String]
    /// Open files besides the three standard ones.
    var leakedFiles: [Int32]
}

private let isHanging = OSAllocatedUnfairLock(initialState: false)

/// Like a real helper, it ends when its input does, also in the middle of a request.
private func endWithInput() {
    Thread.detachNewThread {
        var input = pollfd(fd: STDIN_FILENO, events: 0, revents: 0)
        while poll(&input, 1, -1) >= 0, input.revents & Int16(POLLHUP) == 0 {}
        if !isHanging.withLock({ $0 }) { exit(0) }
    }
}

private struct Helper {
    var crashOn: String?
    var hangOn: String?
    var protocolVersion: Int
    var isDeaf: Bool
    var history: [String] = []
    var loaded: [String: [String: String]] = [:]
    var threads: Int?
    var sessions: [Int: LiveSession] = [:]
    let leakedFiles = (Int32(3)..<200).filter { fcntl($0, F_GETFD) != -1 }

    struct LiveSession {
        var hotWords: [String]
        var pieces: [String] = []
    }

    mutating func run() {
        FileHandle.standardError.write(Data("ready for tests\n".utf8))
        if !isDeaf { endWithInput() }
        while let lengths = readExactly(8) {
            let numbers = lengths.withUnsafeBytes { [$0.loadUnaligned(as: UInt32.self),
                                                     $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)] }
            guard let json = readExactly(Int(numbers[0])), let sound = readExactly(Int(numbers[1])),
                  let request = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                  let op = request["op"] as? String
            else { exit(2) }
            let samples = sound.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            if op == crashOn { crash() }
            if op == hangOn { hang() }
            if isDeaf { close(STDIN_FILENO) }
            handle(op, request, samples)
            if isDeaf { hang() }
        }
    }

    private mutating func handle(_ op: String, _ request: [String: Any], _ samples: [Int16]) {
        let id = request["id"] as? Int ?? 0
        let model = request["model"] as? String ?? ""
        let hotWords = request["hotWords"] as? [String] ?? []
        switch op {
        case "hello":
            answer(id, ["protocol": protocolVersion, "engine": "fake", "version": "1"])
        case "load":
            let files = request["files"] as? [String: String] ?? [:]
            guard files.values.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) else {
                return fail(id, "load_failed", "A file is missing")
            }
            if loaded[model] != files { history.append("load \(model)") }
            loaded[model] = files
            threads = request["threads"] as? Int
            answer(id, ["languages": []])
        case "unload":
            history.append("unload \(model)")
            loaded[model] = nil
            answer(id)
        case "detect":
            guard loaded[model]?["lid"] != nil else { return fail(id, "unknown_model") }
            // The first sample is the number of the candidate that is heard.
            let candidates = request["candidates"] as? [String] ?? []
            let number = Int(samples.first ?? 0)
            var language = candidates.indices.contains(number - 1) ? candidates[number - 1] : nil
            if language?.hasPrefix("zh-") == true { language = "zh" }
            answer(id, ["language": language ?? NSNull(), "probability": 0.9])
        case "transcribe":
            guard loaded[model]?["asr"] ?? loaded[model]?["weights"] != nil else { return fail(id, "unknown_model") }
            transcribe(id, request["language"] as? String, hotWords, samples)
        default:
            handleLive(op, id, request["session"] as? Int ?? 0, model, hotWords, samples)
        }
    }

    private func transcribe(_ id: Int, _ language: String?, _ hotWords: [String], _ samples: [Int16]) {
        if hotWords.contains("slow") { usleep(300_000) }
        if hotWords.contains("crash") { crash() }
        if hotWords.contains("hang") { hang() }
        if hotWords.contains("mute") { return }
        if hotWords.contains("fail") { return fail(id, "failed", "It did not work") }
        if hotWords.contains("garbage") { writeAll(Data("no json\n\n{\"id\":\"x\"}\n{\"event\":\"new\"}\n[1]\n".utf8)) }
        let report = Report(
            threads: threads, language: language, hotWords: hotWords, samples: samples, history: history,
            leakedFiles: leakedFiles)
        let text = (try? JSONEncoder().encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        answer(id, ["text": text, "endsSentence": NSNull()], split: hotWords.contains("split"))
    }

    private mutating func handleLive(
        _ op: String, _ id: Int, _ session: Int, _ model: String, _ hotWords: [String], _ samples: [Int16]
    ) {
        switch op {
        case "live.start":
            guard loaded[model]?["asr"] ?? loaded[model]?["weights"] != nil else { return fail(id, "unknown_model") }
            if hotWords.contains("fail") { return fail(id, "failed") }
            sessions[session] = LiveSession(hotWords: hotWords)
            answer(id)
        case "live.audio":
            guard let live = sessions[session] else { return }
            if live.hotWords.contains("crash") { crash() }
            if live.hotWords.contains("live-error") {
                sessions[session] = nil
                return send(["event": "live.error", "session": session, "error": "failed"])
            }
            // The text is the first sample of every piece, so that it shows the order.
            sessions[session]?.pieces.append(String(samples.first ?? 0))
            let pieces = sessions[session]?.pieces ?? []
            let settled = pieces.dropLast().joined(separator: " ")
            sendText(session, settled, open: (pieces.count > 1 ? " " : "") + (pieces.last ?? ""))
        case "live.finish":
            guard let live = sessions.removeValue(forKey: session) else { return fail(id, "unknown_session") }
            if live.hotWords.contains("hang") { hang() }
            if !live.hotWords.contains("leave-open"), !live.pieces.isEmpty {
                sendText(session, live.pieces.joined(separator: " "), open: "")
            }
            answer(id)
        case "live.cancel":
            sessions[session] = nil
        default:
            fail(id, "unknown_op")
        }
    }

    private func sendText(_ session: Int, _ settled: String, open: String) {
        send(["event": "live", "session": session, "settled": settled, "open": open])
    }

    private func answer(_ id: Int, _ fields: [String: Any] = [:], split: Bool = false) {
        send(fields.merging(["id": id, "ok": true]) { $1 }, split: split)
    }

    private func fail(_ id: Int, _ code: String, _ message: String = "") {
        send(["id": id, "ok": false, "error": code, "message": message])
    }

    private func send(_ line: [String: Any], split: Bool = false) {
        guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
        data.append(UInt8(ascii: "\n"))
        guard split else { return writeAll(data) }
        for start in stride(from: 0, to: data.count, by: 40) {
            writeAll(data[start..<min(start + 40, data.count)])
            usleep(1_000)
        }
    }

    /// Dies like in a crash, but macOS writes no crash report.
    private func crash() -> Never {
        kill(getpid(), SIGKILL)
        exit(1)
    }

    /// Reads nothing and answers nothing any more, until the tests are over.
    private func hang() -> Never {
        isHanging.withLock { $0 = true }
        while getppid() != 1 { usleep(100_000) }
        exit(0)
    }
}

private func readExactly(_ count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        var bytes = [UInt8](repeating: 0, count: min(count - data.count, 1 << 16))
        let got = read(STDIN_FILENO, &bytes, bytes.count)
        guard got > 0 else { return nil }
        data.append(contentsOf: bytes[..<got])
    }
    return data
}

private func writeAll(_ data: Data) {
    data.withUnsafeBytes { bytes in
        var rest = bytes[...]
        while !rest.isEmpty {
            let count = write(STDOUT_FILENO, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
            guard count > 0 else { exit(1) }
            rest = rest.dropFirst(count)
        }
    }
}
