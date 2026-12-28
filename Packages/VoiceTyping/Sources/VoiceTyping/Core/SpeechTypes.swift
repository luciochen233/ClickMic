import Foundation

/// A language to recognize, as a BCP 47 code: "en", "pt-BR", "zh-Hans".
public struct SpeechLanguage: RawRepresentable, Hashable, Codable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ code: String) { rawValue = code }
    public var id: String { rawValue }

    // Encoded as a plain string.
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let english = Self("en")
    public static let german = Self("de")
    public static let spanish = Self("es")
    public static let french = Self("fr")
    public static let brazilianPortuguese = Self("pt-BR")
    public static let japanese = Self("ja")
    public static let korean = Self("ko")
    public static let simplifiedChinese = Self("zh-Hans")
    public static let traditionalChinese = Self("zh-Hant")

    /// Written without spaces between words.
    public var isWrittenWithoutSpaces: Bool {
        ["zh", "ja"].contains { rawValue == $0 || rawValue.hasPrefix($0 + "-") }
    }
}

/// Mono sound with 16 000 samples a second, the only format in this package.
public struct SpeechAudio: Equatable, Sendable {
    public static let sampleRate = 16_000
    public var samples: [Int16]
    public init(samples: [Int16] = []) { self.samples = samples }
    public var duration: TimeInterval { Double(samples.count) / Double(Self.sampleRate) }
}

/// How sound reaches the engine.
public enum RecognitionMode: String, Codable, CaseIterable, Sendable {
    /// The engine hears the sound as it is spoken and may still change its last words.
    case live
    /// The sound is cut at pauses, and the engine hears each part as a whole. Usually more accurate.
    case recording
}

/// What the engine needs to know about one recognition.
public struct RecognitionOptions: Equatable, Sendable {
    public var language: SpeechLanguage
    /// Words that are likely to be said. An engine without hot words ignores them.
    public var hotWords: [String]
    public init(language: SpeechLanguage, hotWords: [String] = []) {
        self.language = language
        self.hotWords = hotWords
    }
}

/// The text of one part of a recording.
public struct RecognizedText: Equatable, Sendable {
    public var text: String
    public var language: SpeechLanguage
    /// False if the engine heard that the speaker goes on after this part, nil if it cannot tell.
    public var endsSentence: Bool?
    public init(text: String, language: SpeechLanguage, endsSentence: Bool? = nil) {
        self.text = text
        self.language = language
        self.endsSentence = endsSentence
    }
}

/// Everything a live recognition has understood so far.
public struct LiveText: Equatable, Sendable {
    /// Words that no longer change, from the start.
    public var settled: String
    /// Newer words that can still change.
    public var open: String
    public init(settled: String = "", open: String = "") {
        self.settled = settled
        self.open = open
    }
}

/// Why voice typing does not work. The app turns these into texts.
public enum SpeechEngineError: Error, Equatable, Sendable {
    /// The engine needs a newer macOS, another Mac, or a part that is missing in this build.
    case engineUnavailable
    /// The language has to be downloaded first.
    case languageNotInstalled(SpeechLanguage)
    case languageNotSupported(SpeechLanguage)
    /// The engine stopped by itself. Trying again starts it anew.
    case engineStopped
    /// The engine did not answer in time.
    case timedOut
    /// What the engine said, for the log. It never holds recognized text.
    case failed(String)
}
