// ClickMic's speech helper for Cohere Transcribe 2, both sizes: sound in, text out. See docs/speech-helper-protocol.md.
//
// One thread reads what ClickMic sends, the main thread recognizes. helpers/shared holds the protocol.
// Recognized text is never written to standard error.

import Foundation
import NaturalLanguage

/// A model that is loaded.
final class Model {
    let files: [String: String]
    let context: OpaquePointer
    /// Only needed for the person's own words.
    private lazy var tokenizer = files["tokenizer"].flatMap(Tokenizer.init(path:))
    private var tree: WordTree?
    private var list: [Int32] = []

    init?(files: [String: String]) {
        guard let tokenizer = files["tokenizer"], let weights = files["weights"],
              let context = cohere_load(tokenizer, weights, files["words"])
        else { return nil }
        self.files = files
        self.context = context
    }

    deinit { cohere_free(context) }

    /// The add-on makes the large model read a list of words. It was only trained with English and at most 50 words.
    private static let mostWords = 50

    /// The same words come again with every sound.
    func expect(_ words: [String]) -> (tree: WordTree, list: [Int32])? {
        guard !words.isEmpty, let tokenizer else { return nil }
        if let tree, tree.words == words { return (tree, list) }
        let tree = WordTree(words: words, tokenizer: tokenizer)
        self.tree = tree
        list = files["words"] == nil ? []
            : tokenizer.tokens(of: " " + words.prefix(Self.mostWords).joined(separator: "; "))
        return (tree, list)
    }
}

var models: [String: Model] = [:]

func load(_ request: Request) {
    guard !request.model.isEmpty, let files = request.fields["files"] as? [String: String],
          files["tokenizer"] != nil, files["weights"] != nil
    else { return fail(request.id, "bad_request", "load needs model and the files tokenizer and weights") }
    if models[request.model]?.files != files {
        // The old one goes first, so that there is never memory for both.
        models[request.model] = nil
        guard let model = Model(files: files) else { return fail(request.id, "load_failed", "could not read the model") }
        models[request.model] = model
    }
    answer(request.id, ["ok": true, "languages": languages])
}

/// The text of what the model has heard last, nil if that failed.
func write(_ model: Model, expecting tree: WordTree? = nil, list: [Int32] = []) -> String? {
    var options = cohere_options()
    // Without fillers such as "um" and words said twice.
    options.clean = 1
    let finder = tree.map(WordFinder.init)
    if let finder {
        options.userdata = Unmanaged.passUnretained(finder).toOpaque()
        options.choose = { finder, scores, count in
            guard let finder, let scores, let count else { return -1 }
            return Unmanaged<WordFinder>.fromOpaque(finder).takeUnretainedValue()
                .choose(UnsafeBufferPointer(start: scores, count: 16_384), count: &count.pointee)
        }
    }
    return withExtendedLifetime(finder) {
        list.withUnsafeBufferPointer { list in
            options.context = list.baseAddress
            options.context_count = Int32(list.count)
            guard let text = cohere_write(model.context, &options) else { return nil }
            defer { free(text) }
            return String(cString: text)
        }
    }
}

func isEnglish(_ text: String) -> Bool {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    return recognizer.languageHypotheses(withMaximum: 1)[.english] ?? 0 >= 0.8
}

func recognize(_ sound: ArraySlice<Float>, with model: Model, words: [String]) -> String? {
    guard sound.contains(where: { $0 != 0 }) else { return "" }
    guard sound.withUnsafeBufferPointer({ cohere_listen(model.context, $0.baseAddress, $0.count) }) != 0 else { return nil }
    guard let expected = model.expect(words), let text = write(model, expecting: expected.tree) else {
        // A text that has no end with the words can have one without them.
        return write(model)
    }
    guard !expected.list.isEmpty, isEnglish(text),
          let better = write(model, expecting: expected.tree, list: expected.list),
          // Much longer means that it repeats itself.
          better.count <= text.count * 3 / 2 + 20
    else { return text }
    return better
}

func transcribe(_ request: Request) {
    guard let model = models[request.model] else { return fail(request.id, "unknown_model") }
    guard let language = request.fields["language"] as? String, languages.contains(language) else {
        return fail(request.id, "unknown_language")
    }
    let words = request.fields["hotWords"] as? [String] ?? []
    var samples = samples(of: request.sound)
    guard !samples.isEmpty else { return answer(request.id, ["ok": true, "text": "", "endsSentence": NSNull()]) }
    // The model gets at least half a second.
    if samples.count < 8_000 { samples += Array(repeating: 0, count: 8_000 - samples.count) }

    // The language is not forced: one download has all of them, and ClickMic does not say which one is spoken.
    var text = "", rest = samples[...]
    while !rest.isEmpty {
        let part = rest.prefix(rest.withUnsafeBufferPointer { cohere_cut($0.baseAddress, $0.count) })
        rest = rest.dropFirst(part.count)
        guard part.count >= 320 else { continue }
        guard let more = recognize(part, with: model, words: words) else {
            if cohere_broken(model.context) != 0 { stop("the graphics processor failed") }
            return fail(request.id, "failed", "recognition")
        }
        let isAsian = (text.last?.unicodeScalars.first?.value ?? 0x3000) >= 0x3000
        text += (isAsian || more.isEmpty ? "" : " ") + more
    }
    text = text.replacingOccurrences(of: "\u{FFFD}", with: "")
    answer(request.id, ["ok": true, "text": writingChinese(text, as: language), "endsSentence": NSNull()])
}

serve { request in
    switch request.op {
    case "hello":
        answer(request.id, ["ok": true, "protocol": 1, "engine": "cohere-transcribe", "version": "2.0"])
    case "load":
        load(request)
    case "unload":
        models[request.model] = nil
        answer(request.id, ["ok": true])
    case "transcribe":
        transcribe(request)
    case "":
        fail(request.id, "bad_request", "no op")
    default:
        fail(request.id, "unknown_op")
    }
}
