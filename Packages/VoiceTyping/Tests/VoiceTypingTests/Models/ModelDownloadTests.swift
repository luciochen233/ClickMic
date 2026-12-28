import Foundation
import Testing
@testable import VoiceTyping

/// Answers the requests of a session without a network. Every test uses a host name of its own.
private final class StubServer: URLProtocol {
    struct Answer: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var pieces: [Data] = []
        /// After every piece, in seconds. Without a pause the session can put pieces together.
        var pause = 0.0
        /// Comes after the pieces.
        var error: URLError.Code?
        var redirection: URL?
        /// Never ends by itself.
        var hangs = false
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: @Sendable (URLRequest) -> Answer] = [:]

    static func start(_ answer: @escaping @Sendable (URLRequest) -> Answer) -> URL {
        let host = UUID().uuidString.lowercased() + ".test"
        lock.withLock { servers[host] = answer }
        return URL(string: "https://\(host)/model.gz")!
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let server = Self.lock.withLock({ Self.servers[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let answer = server(request)
        if answer.pieces.isEmpty, let error = answer.error {
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        if let redirection = answer.redirection {
            // Keeps the headers like the real one.
            var next = request
            next.url = redirection
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        for piece in answer.pieces {
            client?.urlProtocol(self, didLoad: piece)
            Thread.sleep(forTimeInterval: answer.pause)
        }
        if let error = answer.error {
            // The session throws away what it has not passed on when an error follows too fast.
            Thread.sleep(forTimeInterval: 0.05)
            client?.urlProtocol(self, didFailWithError: URLError(error))
        } else if !answer.hangs {
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ModelDownloadTests {
    private let folder: TemporaryFolder
    private let content = Data.noise(100_000)

    init() throws { folder = try TemporaryFolder() }

    private var transport: URLSessionModelTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSessionModelTransport(
            userAgent: "ClickMic", configuration: configuration, folder: folder.url, retryDelay: .milliseconds(1))
    }

    private func download(
        _ url: URL, expectedBytes: Int64? = nil, progress: @escaping @Sendable (Int64) -> Void = { _ in }
    ) async throws -> Data {
        let file = try await transport.download(url, expectedBytes: expectedBytes ?? Int64(content.count), progress: progress)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try folder.contents == [file.lastPathComponent])
        return try Data(contentsOf: file)
    }

    @Test func aFileIsDownloaded() async throws {
        let pieces = [content.prefix(30_000), content.dropFirst(30_000)].map { Data($0) }
        let url = StubServer.start { _ in .init(pieces: pieces) }
        let progress = Recorder<Int64>()
        #expect(try await download(url) { progress.add($0) } == content)
        #expect(progress.values.last == 100_000)
        #expect(progress.values == progress.values.sorted())
        #expect(try folder.contents.isEmpty)
    }

    @Test func theServerLearnsNothingAboutThePerson() async throws {
        let requests = Recorder<URLRequest>()
        let content = content
        let url = StubServer.start { request in
            requests.add(request)
            return .init(headers: ["Set-Cookie": "id=1; Path=/", "Cache-Control": "max-age=3600"], pieces: [content])
        }
        let transport = transport
        for _ in 0..<2 {
            try FileManager.default.removeItem(at: try await transport.download(url, expectedBytes: 100_000) { _ in })
        }
        // Both requests arrive, so nothing came from a cache, and the second one has no cookie.
        #expect(requests.values.count == 2)
        for request in requests.values {
            #expect(request.allHTTPHeaderFields?.filter { !$0.value.isEmpty } == [
                "User-Agent": "ClickMic", "Accept-Language": "*", "Accept-Encoding": "identity",
            ])
        }
        #expect(HTTPCookieStorage.shared.cookies(for: url)?.isEmpty ?? true)
    }

    @Test func onlyHTTPSIsUsed() async throws {
        let plain = URL(string: "http://example.test/model.gz")!
        #expect(await installError { _ = try await download(plain) } == .failed("not https"))

        let requests = Recorder<String>()
        let redirecting = StubServer.start { request in
            requests.add(request.url?.scheme ?? "")
            var target = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            target.scheme = "http"
            return .init(status: 302, redirection: target.url)
        }
        #expect(await installError { _ = try await download(redirecting) } == .server)
        #expect(requests.values == ["https"])
    }

    @Test func aRedirectionToAnotherHTTPSAddressIsFollowed() async throws {
        let content = content
        let target = StubServer.start { _ in .init(pieces: [content]) }
        let url = StubServer.start { _ in .init(status: 302, redirection: target) }
        #expect(try await download(url) == content)
    }

    @Test(arguments: [
        (404, LanguageInstallError.server), (500, .server), (403, .server), (204, .server),
        // A part was sent, but nobody asked for one.
        (206, .server),
    ])
    func everyAnswerButTheFileIsAnError(status: Int, error: LanguageInstallError) async throws {
        let url = StubServer.start { _ in .init(status: status, pieces: [Data("nothing".utf8)]) }
        #expect(await installError { _ = try await download(url) } == error)
        #expect(try folder.contents.isEmpty)
    }

    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, LanguageInstallError.offline), (.timedOut, .offline),
        (.cannotFindHost, .offline), (.secureConnectionFailed, .server), (.badServerResponse, .server),
    ])
    func aFailedConnectionIsReportedAtOnce(code: URLError.Code, error: LanguageInstallError) async throws {
        let requests = Recorder<Bool>()
        let url = StubServer.start { _ in
            requests.add(true)
            return .init(error: code)
        }
        #expect(await installError { _ = try await download(url) } == error)
        #expect(requests.values.count == 1)
    }

    // MARK: Broken connections

    /// Sends 40 000 bytes at a time and then breaks off.
    private func breakingServer(
        tag: String?, understandsRanges: Bool = true, requests: Recorder<URLRequest>
    ) -> URL {
        let content = content
        return StubServer.start { request in
            requests.add(request)
            var start = 0
            if understandsRanges, let range = request.value(forHTTPHeaderField: "Range") {
                start = Int(range.dropFirst("bytes=".count).dropLast())!
            }
            let end = min(start + 40_000, content.count)
            var headers = start > 0 ? ["Content-Range": "bytes \(start)-\(content.count - 1)/\(content.count)"] : [:]
            headers["ETag"] = tag
            // Without ranges, the third try gets everything.
            let isWhole = !understandsRanges && requests.values.count == 3
            return .init(
                status: start > 0 ? 206 : 200, headers: headers,
                pieces: [Data(isWhole ? content : content[start..<end])],
                error: isWhole || end == content.count ? nil : .networkConnectionLost)
        }
    }

    @Test func aBrokenDownloadGoesOnWhereItStopped() async throws {
        let requests = Recorder<URLRequest>()
        let url = breakingServer(tag: "\"v1\"", requests: requests)
        let progress = Recorder<Int64>()
        #expect(try await download(url) { progress.add($0) } == content)
        #expect(requests.values.map { $0.value(forHTTPHeaderField: "Range") } == [nil, "bytes=40000-", "bytes=80000-"])
        #expect(requests.values.map { $0.value(forHTTPHeaderField: "If-Range") } == [nil, "\"v1\"", "\"v1\""])
        #expect(progress.values.last == 100_000)
        #expect(progress.values == progress.values.sorted())
    }

    @Test(arguments: [nil, "W/\"v1\""])
    func withoutAnExactVersionItStartsAgain(tag: String?) async throws {
        let requests = Recorder<URLRequest>()
        let url = breakingServer(tag: tag, understandsRanges: false, requests: requests)
        #expect(try await download(url) == content)
        #expect(requests.values.map { $0.value(forHTTPHeaderField: "Range") } == [nil, nil, nil])
    }

    @Test func aServerThatSendsEverythingAgainIsFine() async throws {
        let requests = Recorder<URLRequest>()
        let url = breakingServer(tag: "\"v1\"", understandsRanges: false, requests: requests)
        #expect(try await download(url) == content)
        #expect(requests.values.count == 3)
    }

    @Test func thePartHasToFit() async throws {
        let content = content
        let url = StubServer.start { request in
            guard request.value(forHTTPHeaderField: "Range") != nil else {
                return .init(headers: ["ETag": "\"v1\""], pieces: [content.prefix(40_000)], error: .networkConnectionLost)
            }
            return .init(status: 206, headers: ["Content-Range": "bytes 0-99999/100000"], pieces: [content])
        }
        #expect(await installError { _ = try await download(url) } == .server)
    }

    @Test func itGivesUpAfterAFewTries() async throws {
        let requests = Recorder<Bool>()
        let content = content
        let url = StubServer.start { _ in
            requests.add(true)
            return .init(pieces: [content.prefix(10_000)], error: .timedOut)
        }
        #expect(await installError { _ = try await download(url) } == .offline)
        #expect(requests.values.count == 10)
        #expect(try folder.contents.isEmpty)
    }

    /// Two gigabytes over a bad network.
    @Test func aDownloadThatGetsFurtherEachTimeIsNotGivenUp() async throws {
        let requests = Recorder<Bool>()
        let content = content
        let url = StubServer.start { request in
            requests.add(true)
            let start = request.value(forHTTPHeaderField: "Range").map { Int($0.dropFirst("bytes=".count).dropLast())! } ?? 0
            let end = min(start + 4_000, content.count)
            var headers = start > 0 ? ["Content-Range": "bytes \(start)-\(content.count - 1)/\(content.count)"] : [:]
            headers["ETag"] = "\"v1\""
            return .init(
                status: start > 0 ? 206 : 200, headers: headers, pieces: [content[start..<end]],
                error: end == content.count ? nil : .networkConnectionLost)
        }
        #expect(try await download(url) == content)
        #expect(requests.values.count == 25)
    }

    // MARK: Limits

    @Test func aFileThatIsTooLargeIsRefused() async throws {
        let progress = Recorder<Int64>()
        // It says so itself.
        let honest = StubServer.start { _ in
            .init(headers: ["Content-Length": "50000000"], pieces: [Data(count: 1000)], hangs: true)
        }
        #expect(await installError { _ = try await download(honest) { progress.add($0) } } == .damaged)
        #expect(progress.values.isEmpty)
        // It does not say so and never stops.
        let endless = StubServer.start { _ in
            .init(pieces: Array(repeating: Data(count: 50_000), count: 10), pause: 0.01, hangs: true)
        }
        #expect(await installError { _ = try await download(endless) { progress.add($0) } } == .damaged)
        #expect(try #require(progress.values.max()) <= 100_000 + 5_000 + 65_536)
        #expect(try folder.contents.isEmpty)
        // A mirror can have packed it a little differently.
        let content = content
        let mirror = StubServer.start { _ in .init(pieces: [content]) }
        #expect(try await download(mirror, expectedBytes: 99_000) == content)
    }

    // MARK: Cancelling and cleaning up

    @Test func aCancelledDownloadLeavesNothingBehind() async throws {
        let url = StubServer.start { _ in .init(pieces: [Data(count: 1000)], hangs: true) }
        let progress = Recorder<Int64>()
        let call = Task { await installError { _ = try await download(url) { progress.add($0) } } }
        #expect(try await eventually { !progress.values.isEmpty })
        call.cancel()
        #expect(await call.value == .cancelled)
        #expect(try folder.contents.isEmpty)
    }

    /// The end can come before anybody waits for it, so this is tried many times.
    @Test func aCancelledTaskEndsToo() async {
        let url = StubServer.start { _ in .init(hangs: true) }
        let transport = transport
        await withTaskGroup(of: LanguageInstallError?.self) { group in
            for _ in 0..<300 {
                group.addTask {
                    withUnsafeCurrentTask { $0?.cancel() }
                    return await installError { _ = try await transport.download(url, expectedBytes: 1) { _ in } }
                }
            }
            for await error in group { #expect(error == .cancelled) }
        }
    }

    @Test func leftOversOfACrashAreRemoved() throws {
        let leftOver = folder.url.appendingPathComponent(".unfinished-crash")
        try FileManager.default.createDirectory(at: leftOver, withIntermediateDirectories: true)
        try content.write(to: leftOver.appendingPathComponent("download"))
        _ = transport
        #expect(try folder.contents.isEmpty)
    }

    /// Everything that goes online is in one file, where it can be reviewed.
    @Test func noOtherFileHasNetworkCode() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
        let sources = package.appendingPathComponent("Sources")
        let names = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        let network = /URLSession\b|URLRequest|NSURLConnection|NWConnection|NWListener|CFSocket|WKWebView|import (Network|WebKit)\b/
        let found = try names.filter {
            try String(contentsOf: sources.appendingPathComponent($0), encoding: .utf8).contains(network)
        }
        #expect(found == ["VoiceTyping/Models/ModelDownload.swift"])
    }
}
