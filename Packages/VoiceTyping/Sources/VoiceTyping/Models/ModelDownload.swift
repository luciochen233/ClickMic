import Foundation

/// Downloads models over HTTPS. This is the only file of the package that goes online.
///
/// The server learns the address of the file and nothing about the person: no cookies, no language, no version of macOS.
public final class URLSessionModelTransport: ModelTransport {
    /// How often in a row a connection can fail without a single new byte. With the pauses this is most of a minute.
    private static let attempts = 10
    private let session: URLSession
    private let folder: URL
    private let retryDelay: Duration

    /// Only the way to connect is taken from the configuration, such as a proxy.
    public convenience init(userAgent: String = "ClickMic", configuration: URLSessionConfiguration = .ephemeral) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceTypingDownloads", isDirectory: true)
        self.init(userAgent: userAgent, configuration: configuration, folder: folder, retryDelay: .seconds(1))
    }

    init(userAgent: String, configuration: URLSessionConfiguration, folder: URL, retryDelay: Duration) {
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        // Without a value for the language, macOS would send the languages of the person.
        configuration.httpAdditionalHeaders = [
            "User-Agent": userAgent, "Accept-Language": "*", "Accept-Encoding": "identity",
        ]
        configuration.waitsForConnectivity = false
        // The first is the longest silence, the second is for the whole file, which can have 2 GB.
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 12 * 3600
        session = URLSession(configuration: configuration)
        self.folder = folder
        self.retryDelay = retryDelay
        WorkFolder.removeLeftOvers(in: folder)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func download(
        _ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> URL {
        guard url.scheme == "https" else { throw LanguageInstallError.failed("not https") }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let work = try WorkFolder(in: folder)
            defer { work.remove() }
            let unfinished = work.url.appendingPathComponent("download")
            let receiver = try Receiver(unfinished, expectedBytes: expectedBytes, progress: progress)
            defer { receiver.close() }
            var attempt = 0
            var furthest: Int64 = 0
            while true {
                do {
                    try await receiver.receive(url, with: session)
                    break
                } catch let error as URLError where error.isConnectionProblem && receiver.received > 0 {
                    // The connection broke in the middle, for example because the Mac changed to another network.
                    // As long as each connection gets further, a large file may take as many as it needs.
                    if receiver.received > furthest { attempt = 0 }
                    furthest = max(furthest, receiver.received)
                    attempt += 1
                    guard attempt < Self.attempts else { throw error }
                    try await Task.sleep(for: retryDelay * attempt)
                }
            }
            let finished = folder.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: unfinished, to: finished)
            return finished
        } catch let error as URLError {
            throw error.code == .cancelled ? LanguageInstallError.cancelled : error.isConnectionProblem ? .offline : .server
        } catch {
            throw LanguageInstallError(error, neededBytes: expectedBytes)
        }
    }
}

private extension URLError {
    var isConnectionProblem: Bool {
        [
            .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .dnsLookupFailed,
            .cannotConnectToHost, .internationalRoamingOff, .callIsActive, .dataNotAllowed,
        ].contains(code)
    }
}

/// Writes one download into a file, over as many connections as it takes.
///
/// Only the end of a connection needs a lock. For the rest, the session calls from one queue, and `receive` waits until
/// the session is done.
private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: FileHandle
    private let expectedBytes: Int64
    /// A mirror can have packed the file a little differently. More than this is not the file.
    private let limit: Int64
    private let progress: @Sendable (Int64) -> Void
    private(set) var received: Int64 = 0
    /// The server's name for exactly this content. Without it, a broken download starts again.
    private var version: String?
    private var problem: LanguageInstallError?

    private let lock = NSLock()
    /// How the connection ended, if nobody was waiting yet. This happens when the task is cancelled right at the start.
    private var end: Result<Void, any Error>?
    private var waiting: CheckedContinuation<Void, any Error>?

    init(_ url: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        file = try FileHandle(forWritingTo: url)
        self.expectedBytes = expectedBytes
        limit = expectedBytes + expectedBytes / 20 + 65_536
        self.progress = progress
    }

    func close() { try? file.close() }

    func receive(_ url: URL, with session: URLSession) async throws {
        var request = URLRequest(url: url)
        if received > 0, let version {
            request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range")
            // If the content is another one by now, the server sends all of it.
            request.setValue(version, forHTTPHeaderField: "If-Range")
        }
        let task = session.dataTask(with: request)
        task.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let end = lock.withLock {
                    if self.end == nil { waiting = continuation }
                    return self.end
                }
                if let end { continuation.resume(with: end) } else { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Without a new request, the answer is the redirection itself, which counts as an error.
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let response = response as? HTTPURLResponse
        switch response?.statusCode {
        case 200:
            received = 0
            do { try file.truncate(atOffset: 0) } catch { problem = LanguageInstallError(error, neededBytes: expectedBytes) }
            let tag = response?.value(forHTTPHeaderField: "ETag")
            // A tag that starts with W/ stands for similar content, which is not enough to put two halves together.
            version = tag?.hasPrefix("\"") == true ? tag : nil
        case 206 where response?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(received)-") == true:
            break
        default:
            problem = .server
        }
        if problem == nil, let response, received + response.expectedContentLength > limit { problem = .damaged }
        completionHandler(problem == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard problem == nil else { return }
        do {
            guard received + Int64(data.count) <= limit else { throw LanguageInstallError.damaged }
            try file.write(contentsOf: data)
            received += Int64(data.count)
            progress(received)
        } catch {
            problem = LanguageInstallError(error, neededBytes: expectedBytes)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let result = (problem ?? error).map { Result<Void, any Error>.failure($0) } ?? .success(())
        let waiting = lock.withLock {
            if self.waiting == nil { end = result }
            defer { self.waiting = nil }
            return self.waiting
        }
        waiting?.resume(with: result)
    }
}
