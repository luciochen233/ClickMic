import AppKit
import Combine
import VoiceTyping

/// ClickMic's own voice typing: takes the sound of a voice session, shows the preview,
/// and puts the finished text into the text field.
///
/// The recognizer itself is a `SpeechEngine`. This class does not know which one.
@MainActor
final class BuiltInVoiceTyping: ObservableObject {
    /// Who spoke when, and into which app. History needs it.
    struct Utterance {
        let sessionID: UUID
        let startedAt: Date
        let source: UsageEventSource
        let application: FrontmostApplicationMetadata?
    }

    /// Why the last press gave no text in the text field.
    enum Problem: Equatable {
        case noLanguage
        case engine(SpeechEngineError)
        /// The text is on the clipboard, because there was no place to type.
        case copiedInstead
        /// The text is on the clipboard, because ClickMic may not type.
        case noPermission
        /// A password field.
        case secureField
        /// There were no words in the sound. The preview only leaves.
        case nothingHeard

        var textKey: String {
            switch self {
            case .noLanguage, .engine(.languageNotInstalled), .engine(.languageNotSupported): "voice_typing.problem.no_language"
            case .engine(.engineUnavailable): "voice_typing.problem.engine_missing"
            case .engine: "voice_typing.problem.stopped"
            case .copiedInstead: "voice_typing.problem.copied"
            case .noPermission: "voice_typing.problem.no_permission"
            case .secureField: "voice_typing.problem.secure_field"
            case .nothingHeard: "voice_typing.announcement.nothing_heard"
            }
        }
    }

    struct Dependencies {
        var showPreview: (VoiceTypingSnapshot) -> Void
        /// In place of the preview, for VoiceOver.
        var announceEnd: (VoiceTypingSnapshot) -> Void
        var dismissPreview: () -> Void
        /// Shows one line when there is no session that could show it.
        var showProblem: (Problem) -> Void
        /// The bundle identifier of the app in front.
        var frontmostApplication: () -> String?
        var insert: (String, @escaping (TextInserter.Outcome) -> Void) -> Void
        var copy: (String, ClipboardWriting) -> Void
        /// Gives the clipboard back at once.
        var cleanUp: () -> Void
    }

    let libraries: [SpeechLanguageLibrary]
    @Published private(set) var problem: Problem?
    /// Nobody can tell whether an app really took the text, or whether a field that looks like one for
    /// passwords is one, so the text can still be copied. It is only in memory.
    @Published private(set) var lastText: String?

    /// Called with every finished text, also if it could not be inserted, but not for a password field.
    var onText: ((Utterance, String, _ endedAt: Date) -> Void)?
    /// Called for a press that must not leave anything behind, not even its sound: there were no words in it, or it
    /// was for a password field.
    var onNothingToKeep: ((Utterance) -> Void)?

    private let preferences: () -> VoiceTypingPreferences
    private let dependencies: Dependencies
    private let idleTime: Duration
    /// After this many seconds, the text only goes into the app it was spoken for.
    private let latestInsertion: TimeInterval
    private var session: VoiceTypingSession?
    private var utterance: Utterance?
    /// Texts go into the text field in the order they were spoken.
    private var lastDelivery: Task<Void, Never>?
    /// How many texts are still on their way after the person let go of the button.
    private var waiting = 0
    /// The person chose something else while the recognizer was busy.
    private var hasNewChoices = false
    private var unloading: Task<Void, Never>?
    /// Went to the clipboard while the person was already speaking again. They do not know it yet.
    private var unreported: (text: String, problem: Problem)?

    init(
        engines: [any SpeechEngine],
        preferences: @escaping () -> VoiceTypingPreferences,
        dependencies: Dependencies,
        idleTime: Duration = .seconds(600),
        latestInsertion: TimeInterval = 3
    ) {
        libraries = engines.filter(\.isAvailable).map { SpeechLanguageLibrary(engine: $0) }
        self.preferences = preferences
        self.dependencies = dependencies
        self.idleTime = idleTime
        self.latestInsertion = latestInsertion
    }

    /// The languages of the chosen engine, or of the first one if this Mac cannot run the chosen one.
    var library: SpeechLanguageLibrary? {
        let chosen = preferences().engine
        return libraries.first { $0.engine.id == chosen } ?? libraries.first
    }

    /// The languages that are switched on and on this Mac.
    var readyLanguages: [SpeechLanguage] {
        guard let library else { return [] }
        // Right after the start nobody has looked yet. The engine says so if one is missing.
        if library.engine.features.recognizesEveryLanguage {
            return library.states.isEmpty ? library.languages : library.installed
        }
        guard !library.states.isEmpty else { return preferences().languages.filter(library.languages.contains) }
        return preferences().languages.filter(library.isInstalled)
    }

    func refresh() async {
        for library in libraries { await library.refresh() }
    }

    /// Looks which languages are here and loads the recognizer, so that the first press does not have to wait.
    func wakeUp() {
        Task {
            await refresh()
            prepare()
        }
    }

    /// The person chose another engine or other languages. An engine that is not used does not have to stay in memory.
    func choicesChanged() {
        hasNewChoices = !isIdle
        guard isIdle else { return }
        let chosen = library?.engine.id
        for engine in libraries.map(\.engine) where engine.id != chosen {
            Task.detached { await engine.unload() }
        }
        prepare()
    }

    /// Nobody speaks, and no text is on its way.
    private var isIdle: Bool { session == nil && waiting == 0 }

    /// Loads the languages that are switched on, unless somebody is speaking.
    func prepare() {
        guard session == nil else { return }
        guard let engine = library?.engine else { return }
        // An engine for one language at a time only uses the first.
        let languages = engine.features.allowsSeveralLanguages ? readyLanguages : Array(readyLanguages.prefix(1))
        guard !languages.isEmpty else { return }
        unloading?.cancel()
        Task {
            try? await engine.prepare(languages)
            if session == nil { unloadWhenIdle() }
        }
    }

    /// `gain` is where the leveler of the microphone starts, nil without one.
    func begin(_ utterance: Utterance, gain: Float? = nil) {
        stopSession()
        unloading?.cancel()
        problem = nil
        self.utterance = utterance
        let choices = preferences()
        let languages = readyLanguages
        guard let engine = library?.engine, !languages.isEmpty else {
            let problem: Problem = library == nil ? .engine(.engineUnavailable) : .noLanguage
            report(problem)
            AppLogger.shared.write("VOICE TYPING phase=start result=rejected reason=\(library == nil ? "no_engine" : "no_language")")
            return
        }
        let mode = engine.features.modes.contains(choices.mode) ? choices.mode : .recording
        let session = VoiceTypingSession(
            engine: engine,
            configuration: VoiceTypingConfiguration(
                mode: mode,
                languages: Self.languages(for: engine.features, ready: languages, choices: choices),
                vocabulary: choices.vocabulary,
                pause: choices.pause,
                gain: gain
            )
        )
        let show = choices.showsPreview ? dependencies.showPreview : dependencies.announceEnd
        session.onChange = { [weak self, weak session] snapshot in
            // A session that is still finishing must not draw over the next one.
            guard let self, self.session === session || self.session == nil else { return }
            show(snapshot)
        }
        self.session = session
        session.start()
        AppLogger.shared.write(
            "VOICE TYPING phase=start engine=\(engine.id.rawValue) mode=\(mode.rawValue) " +
                "languages=\(engine.features.recognizesEveryLanguage ? "all" : languages.map(\.rawValue).joined(separator: ","))"
        )
    }

    private static func languages(
        for features: SpeechEngineFeatures, ready: [SpeechLanguage], choices: VoiceTypingPreferences
    ) -> [SpeechLanguage] {
        // It hears the language by itself. The one it is given only says how to write Chinese.
        if features.recognizesEveryLanguage { return [choices.chinese()] }
        return features.detectsLanguage ? ready : Array(ready.prefix(1))
    }

    func append(_ samples: [Int16], original: [Int16]? = nil) {
        session?.append(samples, original: original)
    }

    /// The person let go of the button. The text follows as soon as the last words are understood.
    func finish() {
        guard let session, let utterance else {
            self.utterance = nil
            return
        }
        self.session = nil
        self.utterance = nil
        waiting += 1
        let endedAt = Date()
        let previous = lastDelivery
        lastDelivery = Task { [weak self] in
            let result = await session.finish()
            await previous?.value
            await self?.deliver(result, of: utterance, endedAt: endedAt)
        }
    }

    func copyLastText() {
        if let lastText { dependencies.copy(lastText, .copy) }
    }

    func cancel() {
        guard session != nil else { return }
        stopSession()
        reportCopiedText()
    }

    private func stopSession() {
        guard let session else { return }
        session.cancel()
        self.session = nil
        utterance = nil
        dependencies.dismissPreview()
        rest()
    }

    /// The app quits or the person chose another tool.
    func shutDown() {
        stopSession()
        unreported = nil
        unloading?.cancel()
        dependencies.dismissPreview()
        dependencies.cleanUp()
        for library in libraries {
            let engine = library.engine
            Task.detached { await engine.unload() }
        }
    }

    private func deliver(_ result: VoiceTypingResult, of utterance: Utterance, endedAt: Date) async {
        waiting -= 1
        let milliseconds = Int(Date().timeIntervalSince(endedAt) * 1_000)
        AppLogger.shared.write(
            "VOICE TYPING phase=finish characters=\(result.text.count) wait_ms=\(milliseconds) " +
                "language=\(result.language?.rawValue ?? "none") result=\(result.error.map(Self.name) ?? "ok")"
        )
        // A problem of an earlier press must not look like one of the press that is running or waiting now.
        if isIdle {
            if let error = result.error {
                problem = .engine(error)
                // The preview already says it.
                if !preferences().showsPreview { report(.engine(error)) }
            } else if result.text.isEmpty {
                problem = .nothingHeard
            }
        }
        if result.text.isEmpty, result.error == nil { onNothingToKeep?(utterance) }
        // macOS can delete a language of its own. The page then has to offer it again.
        if case .languageNotInstalled = result.error { Task { await refresh() } }
        if !result.text.isEmpty {
            let outcome = isTooLate(for: utterance, endedAt: endedAt) ? .noTextField : await withCheckedContinuation { continuation in
                dependencies.insert(result.text) { continuation.resume(returning: $0) }
            }
            lastText = result.text
            // A password must not get into History.
            if outcome == .passwordField {
                onNothingToKeep?(utterance)
            } else {
                onText?(utterance, result.text, endedAt)
            }
            switch outcome {
            case .inserted: break
            case .passwordField: report(.secureField)
            case .noAccessibilityPermission, .noTextField, .failed:
                // The clipboard has room for one text, so an earlier one has to stay in it.
                let text = [unreported?.text, result.text].compactMap { $0 }.joined(separator: "\n")
                dependencies.copy(text, .onlyOnThisMac)
                unreported = (text, outcome == .noAccessibilityPermission ? .noPermission : .copiedInstead)
            }
        }
        reportCopiedText()
        rest()
    }

    /// After the last text: makes up for a new choice, and frees the memory if nothing else happens for a while.
    private func rest() {
        guard isIdle else { return }
        if hasNewChoices { choicesChanged() }
        unloadWhenIdle()
    }

    /// The text normally comes at once. If the recognizer had to be started again, the person may be in another app by
    /// then, for example in a chat, and must not find the text there.
    private func isTooLate(for utterance: Utterance, endedAt: Date) -> Bool {
        guard Date().timeIntervalSince(endedAt) > latestInsertion, let application = utterance.application else { return false }
        return dependencies.frontmostApplication() != application.bundleIdentifier
    }

    private func reportCopiedText() {
        // The next text may have to go to the clipboard as well.
        guard isIdle, let unreported else { return }
        report(unreported.problem)
        self.unreported = nil
    }

    private func report(_ problem: Problem) {
        self.problem = problem
        // While somebody speaks, the preview belongs to that.
        if session == nil { dependencies.showProblem(problem) }
    }

    private func unloadWhenIdle() {
        unloading?.cancel()
        unloading = Task { [weak self, idleTime] in
            try? await Task.sleep(for: idleTime)
            guard !Task.isCancelled, let self, self.session == nil else { return }
            for library in self.libraries { await library.engine.unload() }
        }
    }

    nonisolated static func name(_ error: SpeechEngineError) -> String {
        switch error {
        case .engineUnavailable: "engine_unavailable"
        case let .languageNotInstalled(language): "not_installed language=\(language.rawValue)"
        case let .languageNotSupported(language): "not_supported language=\(language.rawValue)"
        case .engineStopped: "engine_stopped"
        case .timedOut: "timed_out"
        case let .failed(reason): "failed detail=\(reason)"
        }
    }
}
