import Foundation

/// Recognition with a speech helper. Loads a model when it is needed, and again after the helper has died.
package actor SpeechHelperClient {
    package struct Model: Hashable, Sendable {
        /// The name in the protocol.
        package var name: String
        /// The files by their role.
        package var files: [String: URL]
        /// For a small model: it stays loaded and does not count.
        package var isSmall: Bool
        package init(name: String, files: [String: URL], isSmall: Bool = false) {
            self.name = name
            self.files = files
            self.isSmall = isSmall
        }
    }

    private struct LoadedModel {
        /// Shared by everyone who needs the model.
        let loading: Task<Void, any Error>
        var users = 0
        var lastUse = 0
    }

    private let process: SpeechHelperProcess
    private let threads: Int
    private let mostModels: Int
    private var timing: SpeechHelperTiming { process.timing }

    private var connection: SpeechHelperConnection?
    /// What `connection` has loaded.
    private var models: [Model: LoadedModel] = [:]
    private var useCount = 0
    private var closing: Task<SpeechHelperConnection?, Never>?

    /// At most `mostModels` stay loaded. The one that was not used for the longest time goes first.
    package init(process: SpeechHelperProcess, threads: Int, mostModels: Int) {
        self.process = process
        self.threads = threads
        self.mostModels = mostModels
    }

    // MARK: - Requests

    package func load(_ model: Model) async throws {
        let connection = try await use(model)
        release(model, of: connection)
    }

    /// The code of one of the candidates, or nil if nobody speaks.
    package func detectLanguage(in audio: SpeechAudio, candidates: [String], model: Model) async throws -> String? {
        let connection = try await use(model)
        defer { release(model, of: connection) }
        let request = SpeechHelperRequest(.detect, model: model.name, candidates: candidates)
        return try await connection.answer(to: request, audio: audio, timeout: timeout(for: audio)).language
    }

    package func transcribe(
        _ audio: SpeechAudio, language: String, hotWords: [String], model: Model
    ) async throws -> (text: String, endsSentence: Bool?) {
        let connection = try await use(model)
        defer { release(model, of: connection) }
        let request = SpeechHelperRequest(
            .transcribe, model: model.name, language: language, hotWords: hotWords)
        let answer = try await connection.answer(to: request, audio: audio, timeout: timeout(for: audio))
        return (answer.text ?? "", answer.endsSentence)
    }

    package func startLive(language: String, hotWords: [String], model: Model) async throws -> any LiveRecognition {
        let connection = try await use(model)
        let session = HelperLiveSession(connection: connection, timeout: timing.answer) {
            Task { await self.release(model, of: connection) }
        }
        let request = SpeechHelperRequest(
            .liveStart, model: model.name, language: language, hotWords: hotWords, session: session.id)
        do {
            _ = try await connection.answer(to: request, timeout: timing.answer)
        } catch {
            session.cancel()
            throw error
        }
        return HelperLiveRecognition(session)
    }

    /// Ends the helper and with it everything that is loaded.
    package func stop() async {
        connection = nil
        models = [:]
        let closing = Task { await process.close() }
        self.closing = closing
        await closing.value?.waitForExit()
    }

    private func timeout(for audio: SpeechAudio) -> TimeInterval { timing.answer + 2 * audio.duration }

    // MARK: - Models

    /// Returns when the model is loaded. It then stays loaded until `release`.
    private func use(_ model: Model) async throws -> SpeechHelperConnection {
        // Whoever comes after `stop` gets a new helper.
        _ = await closing?.value
        let connection = try await process.connection()
        guard connection.isUsable else { throw SpeechEngineError.engineStopped }
        if connection !== self.connection {
            self.connection = connection
            models = [:]
        }

        useCount += 1
        if models[model] == nil {
            if !model.isSmall { makeRoom(for: 1) }
            models[model] = LoadedModel(loading: load(model, with: connection))
        }
        models[model]?.users += 1
        models[model]?.lastUse = useCount
        guard let loading = models[model]?.loading else { throw SpeechEngineError.engineStopped }
        do {
            try await loading.value
        } catch {
            // The next call tries again.
            if connection === self.connection, models[model]?.loading == loading { models[model] = nil }
            throw error
        }
        return connection
    }

    private func load(_ model: Model, with connection: SpeechHelperConnection) -> Task<Void, any Error> {
        let request = SpeechHelperRequest(
            .load, model: model.name, files: model.files.mapValues(\.path), threads: threads)
        return Task { [timing] in _ = try await connection.answer(to: request, timeout: timing.load) }
    }

    private func release(_ model: Model, of connection: SpeechHelperConnection) {
        guard connection === self.connection else { return }
        models[model]?.users -= 1
        makeRoom(for: 0)
    }

    private func makeRoom(for count: Int) {
        while models.keys.count(where: { !$0.isSmall }) + count > mostModels {
            // More than the limit is better than taking a model away from someone who is speaking.
            guard let oldest = models.filter({ !$0.key.isSmall && $0.value.users == 0 })
                .min(by: { $0.value.lastUse < $1.value.lastUse })?.key else { return }
            models[oldest] = nil
            connection?.request(SpeechHelperRequest(.unload, model: oldest.name), timeout: timing.load) { _ in }
        }
    }
}
