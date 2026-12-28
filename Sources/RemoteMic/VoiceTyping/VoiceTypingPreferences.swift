import Foundation
import VoiceTyping

/// The person's choices for ClickMic's own voice typing.
struct VoiceTypingPreferences: Codable, Equatable {
    var engine: SpeechEngineID = .tinyASR
    var mode: RecognitionMode = .live
    /// The languages the person speaks. With several, ClickMic listens which one it is.
    var languages: [SpeechLanguage] = []
    /// The silence that ends a part in recording mode, in seconds.
    var pause: TimeInterval = 0.4
    var showsPreview = true
    var vocabulary = Vocabulary()
    /// How Chinese is written by a recognizer that knows every language. Nil until the person has chosen.
    var writesTraditionalChinese: Bool?

    init() {}

    /// A missing or unknown value falls back to its default, so that older and newer files stay readable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, or fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        engine = value(.engine, or: engine)
        mode = value(.mode, or: mode)
        languages = value(.languages, or: languages)
        pause = value(.pause, or: pause)
        showsPreview = value(.showsPreview, or: showsPreview)
        vocabulary = value(.vocabulary, or: vocabulary)
        writesTraditionalChinese = try? container.decodeIfPresent(Bool.self, forKey: .writesTraditionalChinese)
        self = sanitized
    }

    /// Values from a file can be anything.
    var sanitized: Self {
        var copy = self
        var seen = Set<SpeechLanguage>()
        copy.languages = languages.filter { !$0.rawValue.isEmpty && $0.rawValue.count <= 20 && seen.insert($0).inserted }
        let range = VoiceTypingConfiguration.pauseRange
        copy.vocabulary = vocabulary.cleaned()
        copy.pause = pause.isFinite ? min(max(pause, range.lowerBound), range.upperBound) : 0.4
        return copy
    }

    /// A language that was just installed is switched on, one that was removed is switched off.
    mutating func setLanguage(_ language: SpeechLanguage, on isOn: Bool, keepingOthers: Bool = false) {
        if isOn {
            if !languages.contains(language) { languages.append(language) }
        } else if !keepingOthers {
            languages.removeAll { $0 == language }
        }
    }

    /// The first language is the one that is used if a recognizer cannot tell languages apart.
    mutating func putFirst(_ language: SpeechLanguage) {
        languages.removeAll { $0 == language }
        languages.insert(language, at: 0)
    }

    /// Without a choice, the languages that the person has added decide, then the ones of this Mac.
    func chinese(macLanguages: [String] = Locale.preferredLanguages) -> SpeechLanguage {
        if let writesTraditionalChinese { return writesTraditionalChinese ? .traditionalChinese : .simplifiedChinese }
        let variants: [SpeechLanguage] = [.simplifiedChinese, .traditionalChinese]
        if let added = languages.first(where: variants.contains) { return added }
        return macLanguages.lazy.map { Locale.Language(identifier: $0) }.first { $0.languageCode == .chinese }
            .map { $0.maximalIdentifier.contains("Hant") ? .traditionalChinese : .simplifiedChinese } ?? .simplifiedChinese
    }

    private enum CodingKeys: String, CodingKey {
        case engine, mode, languages, pause, showsPreview, vocabulary, writesTraditionalChinese
    }
}
