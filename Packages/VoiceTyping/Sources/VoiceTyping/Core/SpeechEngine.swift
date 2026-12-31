import Foundation

public struct SpeechEngineID: RawRepresentable, Hashable, Codable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let tinyASR = Self(rawValue: "tinyasr")
    public static let appleSpeech = Self(rawValue: "apple-speech")
    public static let qwen3ASR = Self(rawValue: "qwen3-asr")
    public static let cohereTranscribeNano = Self(rawValue: "cohere-transcribe")
    public static let cohereTranscribe2 = Self(rawValue: "cohere-transcribe-2")
}

public struct SpeechEngineFeatures: Equatable, Sendable {
    public var languages: [SpeechLanguage]
    public var modes: Set<RecognitionMode>
    /// For live mode, it recognizes the unfinished sentence again and again. `startLive` is then never called.
    public var repeatsForLive: Bool
    public var usesHotWords: Bool
    /// It does not hear more hot words than this well, so it only gets the newest ones.
    public var hotWordLimit: Int?
    public var detectsLanguage: Bool
    /// Writes down every one of its languages without being told which one is spoken.
    public var recognizesEveryLanguage: Bool
    /// False if macOS keeps the languages and deletes them by itself.
    public var removesLanguages: Bool
    /// A person can speak several languages without choosing one first.
    public var allowsSeveralLanguages: Bool { detectsLanguage || recognizesEveryLanguage }

    public init(
        languages: [SpeechLanguage], modes: Set<RecognitionMode>, usesHotWords: Bool, detectsLanguage: Bool,
        recognizesEveryLanguage: Bool = false, removesLanguages: Bool = true, hotWordLimit: Int? = nil,
        repeatsForLive: Bool = false
    ) {
        self.languages = languages
        self.modes = modes
        self.repeatsForLive = repeatsForLive
        self.usesHotWords = usesHotWords
        self.hotWordLimit = hotWordLimit
        self.detectsLanguage = detectsLanguage
        self.recognizesEveryLanguage = recognizesEveryLanguage
        self.removesLanguages = removesLanguages
    }
}

/// A speech recognizer. To add one, write a type like this and add it to the app's list of engines:
/// everything else (cutting at pauses, the preview, hot words and corrections, settings) works with any engine.
///
/// All calls may come from any thread. Text and sound never go into the log.
public protocol SpeechEngine: Sendable {
    var id: SpeechEngineID { get }
    var features: SpeechEngineFeatures { get }
    /// False if this Mac or this build cannot run the engine at all.
    var isAvailable: Bool { get }
    /// Downloads and removes languages.
    var installer: any SpeechLanguageInstaller { get }

    /// Loads what the languages need, so that the first words do not have to wait. Can be called again at any time.
    func prepare(_ languages: [SpeechLanguage]) async throws

    /// The language that is spoken, or nil if nobody speaks. Only called if `features.detectsLanguage`.
    func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage?

    /// The text of a finished piece of sound. An empty text means that nobody spoke.
    func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText

    /// Starts to recognize while someone is speaking. Only called if `features.modes` has `.live`
    /// and not `features.repeatsForLive`.
    func startLive(options: RecognitionOptions) async throws -> any LiveRecognition

    /// Frees memory. The next call loads everything again.
    func unload() async
}

/// One live recognition. The caller appends sound in order, then calls `finish` or `cancel` once.
/// After `finish` it can still call `cancel`, if the last text takes too long.
public protocol LiveRecognition: Sendable {
    /// Each value replaces the one before it. Ends after `finish` has delivered the last text (with an empty `open`),
    /// ends at once after `cancel`, and throws a `SpeechEngineError` if the engine fails.
    var updates: AsyncThrowingStream<LiveText, any Error> { get }
    /// Does not wait for the recognition. Calls made one after the other keep their order.
    func append(_ audio: SpeechAudio)
    func finish()
    func cancel()
}

public enum LanguageInstallState: Equatable, Sendable {
    /// With the size of the download, if known.
    case notInstalled(downloadBytes: Int64?)
    /// From 0 to 1.
    case installing(progress: Double)
    case installed(bytes: Int64?)
    /// This engine does not have the language on this Mac.
    case unsupported
}

public enum LanguageInstallError: Error, Equatable, Sendable {
    case offline
    /// The server did not deliver the file.
    case server
    /// The file is not the expected one.
    case damaged
    case diskFull(neededBytes: Int64)
    case cancelled
    case failed(String)
}

/// Downloads the languages of one engine. This is the only part of voice typing that goes online,
/// and only after a person has asked for a language.
public protocol SpeechLanguageInstaller: Sendable {
    func state(of language: SpeechLanguage) async -> LanguageInstallState
    /// Other languages that come and go with this one, because they share a download.
    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage]
    /// Returns when the language is ready. Throws a `LanguageInstallError`. Cancel the task to stop the download.
    /// Asking twice for the same download joins the one that is running.
    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws
    func remove(_ language: SpeechLanguage) async throws
}
