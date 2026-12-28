import Foundation

public struct VoiceTypingConfiguration: Equatable, Sendable {
    public static let pauseRange: ClosedRange<TimeInterval> = 0.3...0.5

    public var mode: RecognitionMode
    /// One language, or several to choose from by listening.
    public var languages: [SpeechLanguage]
    public var vocabulary: Vocabulary
    /// The silence that ends a part in recording mode, in seconds.
    public var pause: TimeInterval
    public init(
        mode: RecognitionMode,
        languages: [SpeechLanguage],
        vocabulary: Vocabulary = Vocabulary(),
        pause: TimeInterval = 0.4
    ) {
        self.mode = mode
        self.languages = languages
        self.vocabulary = vocabulary
        self.pause = pause
    }
}

/// What the preview shows.
public struct VoiceTypingSnapshot: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// The person is speaking or about to.
        case listening
        /// The person has let go, and the last words are on their way.
        case finishing
        /// The text is complete.
        case finished
        case failed(SpeechEngineError)
    }

    public var phase: Phase
    /// With corrections.
    public var text: LiveText
    /// How loud the sound is, from 0 to 1.
    public var level: Double
    /// The language in use, once it is known.
    public var language: SpeechLanguage?
    /// Recording mode: a part has been cut off and is being recognized.
    public var isRecognizing: Bool
    public init(
        phase: Phase = .idle, text: LiveText = LiveText(), level: Double = 0,
        language: SpeechLanguage? = nil, isRecognizing: Bool = false
    ) {
        self.phase = phase
        self.text = text
        self.level = level
        self.language = language
        self.isRecognizing = isRecognizing
    }
}

public struct VoiceTypingResult: Equatable, Sendable {
    /// The finished text with corrections. Empty if nobody spoke.
    public var text: String
    public var language: SpeechLanguage?
    /// Set if the engine failed. `text` then holds what was understood before that.
    public var error: SpeechEngineError?
    public init(text: String, language: SpeechLanguage? = nil, error: SpeechEngineError? = nil) {
        self.text = text
        self.language = language
        self.error = error
    }
}

/// Turns the sound of one press of the voice button into text, with any engine.
///
/// The caller calls `start`, `append` for every piece of sound, and then `finish` or `cancel`.
@MainActor
public final class VoiceTypingSession {
    /// Called for every change, also of the level.
    public var onChange: ((VoiceTypingSnapshot) -> Void)?
    public private(set) var snapshot = VoiceTypingSnapshot()

    public init(engine: any SpeechEngine, configuration: VoiceTypingConfiguration) {}

    public func start() {}
    public func append(_ samples: [Int16]) {}
    /// Waits for the last words. Always returns, also if the engine fails or hangs.
    public func finish() async -> VoiceTypingResult { VoiceTypingResult(text: "") }
    public func cancel() {}
}
