import Foundation
#if canImport(Speech)
import AVFoundation
import os
import Speech
#endif

/// The speech recognizer that is part of macOS 26 and later. macOS keeps its languages and downloads them.
///
/// It does not listen for hot words (tried with macOS 27.3) and does not tell which language is spoken.
public struct AppleSpeechEngine: SpeechEngine {
    public let id = SpeechEngineID.appleSpeech
    public let features = SpeechEngineFeatures(
        languages: [
            .english, .german, .spanish, .french, .brazilianPortuguese,
            .japanese, .korean, .simplifiedChinese, .traditionalChinese,
        ],
        modes: [.live, .recording],
        usesHotWords: false,
        detectsLanguage: false,
        removesLanguages: false
    )
    public let installer: any SpeechLanguageInstaller
    private let locale: Locale

    /// `locale` decides between regions of a language, such as American and British English.
    public init(locale: Locale = .current) {
        self.locale = locale
        installer = AppleSpeechInstaller(locale: locale)
    }

    public var isAvailable: Bool {
        if #available(macOS 26, *) { SpeechTranscriber.isAvailable } else { false }
    }

    public func prepare(_ languages: [SpeechLanguage]) async throws {
        guard #available(macOS 26, *) else { throw SpeechEngineError.engineUnavailable }
        for language in languages {
            let transcriber = try await AppleSpeech.transcriber(for: language, near: locale, live: true)
            try await AppleSpeech.keepInstalled(transcriber)
            let analyzer = AppleSpeech.analyzer(for: transcriber)
            try await analyzer.prepareToAnalyze(in: AppleSpeech.format(for: transcriber, language: language))
            await analyzer.cancelAndFinishNow()
        }
    }

    public func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? {
        nil
    }

    public func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        guard #available(macOS 26, *) else { throw SpeechEngineError.engineUnavailable }
        let recognition = try await AppleLiveRecognition(
            transcriber: AppleSpeech.transcriber(for: options.language, near: locale, live: false), language: options.language
        )
        return try await withTaskCancellationHandler {
            recognition.append(audio)
            recognition.finish()
            var text = LiveText()
            for try await update in recognition.updates { text = update }
            try Task.checkCancellation()
            return RecognizedText(text: text.settled + text.open, language: options.language)
        } onCancel: {
            recognition.cancel()
        }
    }

    public func startLive(options: RecognitionOptions) async throws -> any LiveRecognition {
        guard #available(macOS 26, *) else { throw SpeechEngineError.engineUnavailable }
        return try await AppleLiveRecognition(
            transcriber: AppleSpeech.transcriber(for: options.language, near: locale, live: true), language: options.language
        )
    }

    public func unload() async {
        if #available(macOS 26, *) { await SpeechModels.endRetention() }
    }

    /// The same language as people write it in the person's own region, if macOS has that.
    static func candidates(for language: SpeechLanguage, near locale: Locale) -> [String] {
        let usual: String
        switch language {
        case .english: usual = "en_US"
        case .german: usual = "de_DE"
        case .spanish: usual = "es_ES"
        case .french: usual = "fr_FR"
        case .japanese: usual = "ja_JP"
        case .korean: usual = "ko_KR"
        // The region belongs to the choice itself here.
        case .brazilianPortuguese: return ["pt_BR"]
        case .simplifiedChinese: return ["zh_CN"]
        case .traditionalChinese: return ["zh_TW"]
        default: return [language.rawValue]
        }
        guard locale.language.languageCode?.identifier == language.rawValue,
              let region = locale.region?.identifier else { return [usual] }
        let own = "\(language.rawValue)_\(region)"
        return own == usual ? [usual] : [own, usual]
    }
}

struct AppleSpeechInstaller: SpeechLanguageInstaller {
    let locale: Locale

    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] { [] }

    func state(of language: SpeechLanguage) async -> LanguageInstallState {
        guard #available(macOS 26, *),
              let transcriber = try? await AppleSpeech.transcriber(for: language, near: locale, live: true)
        else { return .unsupported }
        // The status below says "supported" for a language that is here because another app or macOS uses it.
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        if transcriber.selectedLocales.allSatisfy({ installed.contains($0.identifier(.bcp47)) }) {
            return .installed(bytes: nil)
        }
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed: return .installed(bytes: nil)
        // "Downloading" also means that macOS waits for a better moment, which can take days. Adding the language
        // again joins that download.
        case .supported, .downloading: return .notInstalled(downloadBytes: nil)
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard #available(macOS 26, *) else { throw LanguageInstallError.failed("macos_too_old") }
        do {
            let transcriber = try await AppleSpeech.transcriber(for: language, near: locale, live: true)
            // The request reserves the language and fails if there is no room.
            await AppleSpeech.makeRoom(for: transcriber)
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                try await AppleSpeech.keepInstalled(transcriber)
                progress(1)
                return
            }
            let watcher = Task {
                var last = 0.0
                while !Task.isCancelled {
                    let now = min(max(request.progress.fractionCompleted, last), 1)
                    if now > last { progress(now) }
                    last = now
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            defer { watcher.cancel() }
            try await withTaskCancellationHandler {
                try await request.downloadAndInstall()
            } onCancel: {
                request.progress.cancel()
            }
            try Task.checkCancellation()
            progress(1)
        } catch {
            throw Self.installError(from: error, isCancelled: Task.isCancelled)
        }
    }

    /// macOS deletes the language when no app needs it any more.
    func remove(_ language: SpeechLanguage) async throws {
        guard #available(macOS 26, *),
              let transcriber = try? await AppleSpeech.transcriber(for: language, near: locale, live: true)
        else { return }
        for locale in transcriber.selectedLocales { await AssetInventory.release(reservedLocale: locale) }
    }

    /// Which reserved language gives way to the wanted one. Nothing if there is room, or if it has its place already.
    static func unneeded(_ reserved: [String], wanted: [String], inUse: String?, limit: Int) -> Int? {
        guard reserved.count >= limit, !wanted.allSatisfy(reserved.contains) else { return nil }
        return reserved.firstIndex { $0 != inUse && !wanted.contains($0) }
    }

    static func installError(from error: any Error, isCancelled: Bool) -> LanguageInstallError {
        if let error = error as? LanguageInstallError { return error }
        if isCancelled || error is CancellationError { return .cancelled }
        var current: NSError? = error as NSError
        while let error = current {
            switch (error.domain, error.code) {
            case (NSCocoaErrorDomain, NSUserCancelledError), (NSURLErrorDomain, NSURLErrorCancelled): return .cancelled
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
                return .diskFull(neededBytes: 0)
            case (NSURLErrorDomain, NSURLErrorBadServerResponse): return .server
            case (NSURLErrorDomain, _): return .offline
            default: current = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        let error = error as NSError
        return .failed("\(error.domain) \(error.code)")
    }
}

@available(macOS 26, *)
enum AppleSpeech {
    static func transcriber(
        for language: SpeechLanguage, near locale: Locale, live: Bool
    ) async throws -> SpeechTranscriber {
        for candidate in AppleSpeechEngine.candidates(for: language, near: locale) {
            let wanted = Locale(identifier: candidate)
            // Without this region, macOS answers with any other region of the language, and not always the same one.
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: wanted),
                  supported.region == wanted.region else { continue }
            return SpeechTranscriber(
                locale: supported,
                transcriptionOptions: [],
                reportingOptions: live ? [.volatileResults] : [],
                attributeOptions: []
            )
        }
        throw SpeechEngineError.languageNotSupported(language)
    }

    /// Tells macOS that this app needs the language, so that it does not delete it.
    static func keepInstalled(_ transcriber: SpeechTranscriber) async throws {
        await makeRoom(for: transcriber)
        let reserved = await AssetInventory.reservedLocales.map { $0.identifier(.bcp47) }
        for locale in transcriber.selectedLocales where !reserved.contains(locale.identifier(.bcp47)) {
            _ = try await AssetInventory.reserve(locale: locale)
        }
        lastUsed.withLock { $0 = transcriber.selectedLocales.first?.identifier(.bcp47) }
    }

    /// The language that the person speaks at the moment.
    private static let lastUsed = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// An app can only keep a few languages. The one that gives way can be downloaded again.
    static func makeRoom(for transcriber: SpeechTranscriber) async {
        let reserved = await AssetInventory.reservedLocales
        guard let unneeded = AppleSpeechInstaller.unneeded(
            reserved.map { $0.identifier(.bcp47) }, wanted: transcriber.selectedLocales.map { $0.identifier(.bcp47) },
            inUse: lastUsed.withLock { $0 }, limit: AssetInventory.maximumReservedLocales
        ) else { return }
        await AssetInventory.release(reservedLocale: reserved[unneeded])
    }

    static func analyzer(for transcriber: SpeechTranscriber) -> SpeechAnalyzer {
        // The model stays loaded for the next press of the button.
        SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
    }

    static func format(for transcriber: SpeechTranscriber, language: SpeechLanguage) async throws -> AVAudioFormat {
        // There is no format for a language that is not on this Mac. macOS can delete one at any time.
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber], considering: AudioFeed.sourceFormat
        ) else { throw SpeechEngineError.languageNotInstalled(language) }
        return format
    }
}

/// Turns the sound of the microphone into buffers in the format that the recognizer wants.
/// Used by one thread at a time.
final class AudioFeed {
    static let sourceFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(SpeechAudio.sampleRate), channels: 1, interleaved: true
    )!
    private let format: AVAudioFormat
    private let converter: AVAudioConverter?

    init(format: AVAudioFormat) throws {
        self.format = format
        if format == Self.sourceFormat {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: Self.sourceFormat, to: format) else {
                throw SpeechEngineError.failed("no_audio_converter")
            }
            self.converter = converter
        }
    }

    func buffer(for samples: [Int16]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let source = AVAudioPCMBuffer(
                  pcmFormat: Self.sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)
              ), let target = source.int16ChannelData
        else { return nil }
        source.frameLength = source.frameCapacity
        samples.withUnsafeBufferPointer { target[0].update(from: $0.baseAddress!, count: samples.count) }
        guard let converter else { return source }
        let ratio = format.sampleRate / Self.sourceFormat.sampleRate
        guard let converted = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount((Double(samples.count) * ratio).rounded(.up)) + 64
        ) else { return nil }
        var isTaken = false
        let status = converter.convert(to: converted, error: nil) { _, status in
            // More sound may follow, so the converter keeps what it has not used yet.
            status.pointee = isTaken ? .noDataNow : .haveData
            defer { isTaken = true }
            return isTaken ? nil : source
        }
        return status == .error || converted.frameLength == 0 ? nil : converted
    }
}

@available(macOS 26, *)
final class AppleLiveRecognition: LiveRecognition, @unchecked Sendable {
    let updates: AsyncThrowingStream<LiveText, any Error>

    private let analyzer: SpeechAnalyzer
    private let output: AsyncThrowingStream<LiveText, any Error>.Continuation
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let lock = NSLock()
    /// Guarded by `lock`.
    private let feed: AudioFeed
    private var isOpen = true
    private var tasks: [Task<Void, Never>] = []

    init(transcriber: SpeechTranscriber, language: SpeechLanguage) async throws {
        let (updates, output) = AsyncThrowingStream<LiveText, any Error>.makeStream()
        let (sound, input) = AsyncStream<AnalyzerInput>.makeStream()
        self.updates = updates
        self.output = output
        self.input = input
        analyzer = AppleSpeech.analyzer(for: transcriber)
        do {
            let format = try await AppleSpeech.format(for: transcriber, language: language)
            feed = try AudioFeed(format: format)
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: sound)
        } catch {
            throw Self.engineError(from: error)
        }
        let reader = Task { [output, analyzer] in
            var text = LiveText()
            do {
                for try await result in transcriber.results {
                    let words = String(result.text.characters)
                    if result.isFinal {
                        text = LiveText(settled: text.settled + words)
                    } else {
                        text.open = words
                    }
                    output.yield(text)
                }
                output.yield(LiveText(settled: text.settled + text.open))
                output.finish()
            } catch {
                output.finish(throwing: Self.engineError(from: error))
                await analyzer.cancelAndFinishNow()
            }
        }
        lock.withLock { tasks.append(reader) }
    }

    func append(_ audio: SpeechAudio) {
        lock.withLock {
            // A tenth of a second at a time, as from a microphone.
            guard isOpen else { return }
            for start in stride(from: 0, to: audio.samples.count, by: 1_600) {
                let piece = Array(audio.samples[start..<min(start + 1_600, audio.samples.count)])
                if let buffer = feed.buffer(for: piece) { input.yield(AnalyzerInput(buffer: buffer)) }
            }
        }
    }

    func finish() {
        lock.withLock {
            guard isOpen else { return }
            isOpen = false
            input.finish()
            tasks.append(Task { [analyzer, output] in
                do {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                } catch {
                    output.finish(throwing: Self.engineError(from: error))
                }
            })
        }
    }

    func cancel() {
        let running = lock.withLock {
            isOpen = false
            defer { tasks = [] }
            return tasks
        }
        input.finish()
        output.finish()
        for task in running { task.cancel() }
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    private static func engineError(from error: any Error) -> SpeechEngineError {
        if let error = error as? SpeechEngineError { return error }
        let error = error as NSError
        return .failed("\(error.domain) \(error.code)")
    }
}
