import Foundation
import Testing
@testable import RemoteMic

@Suite("App logger")
struct AppLoggerTests {
    @Test func writesRecordsWithStableSequenceAndMetadata() throws {
        let harness = try LoggerHarness()

        harness.logger.write("APP START")
        harness.logger.flush()

        let lines = try harness.lines()
        #expect(lines.count == 1)
        #expect(lines[0].contains("pid=4242 ver=1.9_beta build=121_rc seq=0 APP START"))
    }

    @Test func normalizesControlsAndLineSeparators() throws {
        let harness = try LoggerHarness()

        harness.logger.write("first\nsecond\rthird\tfourth\u{0000}中文\u{2028}last")
        harness.logger.flush()

        let lines = try harness.lines()
        #expect(lines[0].contains("first second third fourth 中文 last"))
        let message = lines[0].trimmingCharacters(in: .newlines)
        #expect(!message.contains("\n"))
        #expect(!message.contains("\r"))
        #expect(!message.contains("\t"))
    }

    @Test func writesDiagnosticSummaryAsOrderedRecords() throws {
        let harness = try LoggerHarness()

        harness.logger.writeDiagnosticSummary(
            "ClickMic first-use diagnostics\ndiagnostic_schema=3\nrecent_events:\n- event=1\nsecond\rthird",
            event: "ONBOARDING DIAGNOSTICS"
        )
        harness.logger.flush()

        let lines = try harness.lines()
        #expect(lines.count == 8)
        #expect(lines[0].contains("seq=0 ONBOARDING DIAGNOSTICS BEGIN"))
        #expect(lines[1].contains("seq=1 ONBOARDING DIAGNOSTICS FIELD ClickMic first-use diagnostics"))
        #expect(lines[5].contains("seq=5 ONBOARDING DIAGNOSTICS FIELD second"))
        #expect(lines[6].contains("seq=6 ONBOARDING DIAGNOSTICS FIELD third"))
        #expect(lines[7].contains("seq=7 ONBOARDING DIAGNOSTICS END"))
    }

    @Test func logFileIsPlainTextThatOnlyTheUserCanRead() throws {
        let harness = try LoggerHarness()
        harness.logger.write("visible")
        harness.logger.flush()

        #expect(try String(contentsOf: harness.logURL, encoding: .utf8).contains("visible"))
        let attributes = try FileManager.default.attributesOfItem(atPath: harness.logURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.uint16Value == 0o600)
        let folder = try FileManager.default.attributesOfItem(
            atPath: harness.logURL.deletingLastPathComponent().path
        )
        #expect((folder[.posixPermissions] as? NSNumber)?.uint16Value == 0o700)
    }

    @Test func enforcesTheFileSizeLimit() throws {
        let harness = try LoggerHarness(maximumFileSize: 256)

        for index in 0 ..< 20 {
            harness.logger.write(String(repeating: "x", count: 100) + "-\(index)")
        }
        harness.logger.flush()

        let segments = try harness.segmentURLs()
        #expect(segments.count > 1)
        for segment in segments { #expect(try Data(contentsOf: segment).count <= 256) }
        #expect(try harness.allLines().count == 20)
        #expect(harness.failures.isEmpty)
    }

    @Test func defaultLimitIsTenMegabytes() throws {
        #expect(AppLogger.defaultMaximumFileSize == 10_000_000)
        let harness = try LoggerHarness()
        let payload = String(repeating: "x", count: 70_000)
        for index in 0..<40 { harness.logger.write("\(payload) index=\(index)") }
        harness.logger.flush()
        let firstSegments = try harness.segmentURLs()
        #expect(firstSegments.count == 1)
        #expect(try Data(contentsOf: firstSegments[0]).count > 2 * 1_024 * 1_024)

        for index in 40..<160 { harness.logger.write("\(payload) index=\(index)") }
        harness.logger.flush()
        let segments = try harness.segmentURLs()
        #expect(segments.count == 2)
        for segment in segments {
            #expect(try Data(contentsOf: segment).count <= 10_000_000)
        }
        let lines = try harness.allLines()
        #expect(lines.count == 160)
        #expect(lines.contains { $0.hasSuffix("index=0\n") })
        #expect(lines.contains { $0.hasSuffix("index=159\n") })
        #expect(harness.failures.isEmpty)
    }

    @Test func rejectedOversizedRecordDoesNotCreateSequenceGap() throws {
        let harness = try LoggerHarness(maximumFileSize: 400)

        harness.logger.write(String(repeating: "x", count: 2_000))
        harness.logger.write("small_record_after_rejection")
        harness.logger.flush()

        let lines = try harness.lines()
        #expect(lines.count == 2)
        #expect(lines[0].contains("seq=0 small_record_after_rejection"))
        #expect(lines[1].contains("LOG GAP phase=recovered lost_record_count=1"))
        #expect(harness.failures.contains("log_record_too_large"))
    }

    @Test func rotatesWithoutLosingRecords() throws {
        let harness = try LoggerHarness(maximumFileSize: 1024)
        for index in 0..<40 { harness.logger.write("FLOW step=\(index)") }
        harness.logger.flush()
        let urls = try harness.segmentURLs()
        #expect(urls.count > 1)
        for url in urls { #expect(try Data(contentsOf: url).count <= 1024) }
        let lines = try harness.allLines()
        #expect(lines.count == 40)
        for index in 0..<40 { #expect(lines.filter { $0.hasSuffix("FLOW step=\(index)\n") }.count == 1) }
        #expect(harness.failures.isEmpty)
    }

    @Test func repeatedStateKeepsExactCountAndTypedBoundaryOrder() throws {
        let harness = try LoggerHarness()
        for _ in 0..<81 { harness.logger.write("HID FILTER ready=true") }
        harness.logger.writeSynchronously("FLOW phase=failed", at: Date())
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count == 3)
        #expect(lines[0].contains("HID FILTER ready=true"))
        #expect(lines[1].contains("LOG REPEAT repeat_count=80"))
        #expect(lines[2].contains("FLOW phase=failed"))
    }

    @Test func interleavedDiscoveryObservationsKeepCountsAndFailureBoundaries() throws {
        let harness = try LoggerHarness()
        for _ in 1...100 {
            harness.logger.write("BLE CENTRAL state=4 lifecycle=stopped generation=3")
            harness.logger.write("BLE CENTRAL state=5 lifecycle=waitingBluetoothPower(3) generation=3")
            harness.logger.write("BLE SYSTEM CONNECTED CANDIDATES count=0")
            harness.logger.write("BLE SCANNING")
        }
        harness.logger.write("BLE CONNECT TIMEOUT")
        harness.logger.write("BLE READY")
        harness.logger.write("ATVV AUDIO completion=normal pending_samples=0")
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count == 11)
        #expect(lines.filter { $0.contains("aggregation=discovery_observation repeat_count=99") }.count == 4)
        #expect(lines[8].contains("BLE CONNECT TIMEOUT"))
        #expect(lines[9].contains("BLE READY"))
        #expect(lines[10].contains("ATVV AUDIO completion=normal"))
    }

    @Test func discoveryAggregationIsBoundedDuringLongPowerFlapping() throws {
        var uptime: TimeInterval = 0
        let harness = try LoggerHarness(now: {
            defer { uptime += 1 }
            return Date(timeIntervalSince1970: uptime)
        })
        for _ in 1...5_518 {
            for generation in [3, 18, 400] {
                harness.logger.write("BLE CENTRAL state=4 lifecycle=stopped generation=\(generation)")
                harness.logger.write("BLE CENTRAL state=5 lifecycle=waitingBluetoothPower(\(generation)) generation=\(generation)")
            }
            harness.logger.write("BLE SYSTEM CONNECTED CANDIDATES count=0")
            harness.logger.write("BLE SCANNING")
        }
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count < 10_000)
        let repeated = lines.reduce(0) { count, line in
            let field = line.split(separator: " ").first { $0.hasPrefix("repeat_count=") }
            return count + (field.flatMap { Int($0.dropFirst("repeat_count=".count)) } ?? 0)
        }
        let original = lines.filter { !$0.contains("aggregation=discovery_observation") }.count
        #expect(original + repeated == 44_144)
        #expect(lines.contains { $0.contains("first_at_ms=") && $0.contains("last_at_ms=") })
        #expect(harness.failures.isEmpty)
    }

    @Test func ignoredCandidatesAreAggregatedInsteadOfWrittenPerDevice() throws {
        // 扫描一次会看到环境里所有 BLE 设备，每台都会产生一条 BLE ADOPT IGNORED。
        // 不聚合的话条数随环境设备数线性增长，日志会被这类行淹没。
        let harness = try LoggerHarness()
        for _ in 1...60 {
            harness.logger.write("BLE ADOPT IGNORED source=scan reason=identifier_mismatch")
        }
        harness.logger.write("BLE READY")
        harness.logger.flush()
        let lines = try harness.allLines()
        // 首条 + 一条聚合 + BLE READY，共 3 行；不做聚合时这里会是 61 行。
        #expect(lines.count == 3)
        #expect(lines.contains {
            $0.contains("aggregation=discovery_observation repeat_count=59") &&
                $0.contains("last_observation=BLE ADOPT IGNORED source=scan reason=identifier_mismatch")
        })
        #expect(lines.last?.contains("BLE READY") == true)
    }

    @Test func rejectedCandidatesShareABoundedObservationKey() throws {
        let harness = try LoggerHarness()
        for _ in 1...100 {
            harness.logger.write("BLE REJECTED reason=unnamed source=scan")
        }
        harness.logger.write("BLE DISCOVERY_WINDOW phase=completed result=waiting")
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count == 3)
        #expect(lines.contains { $0.contains("repeat_count=99") })
    }

    @Test func typedEventsFlushObservationsAndNewDiscoveryStartsWithAFullRecord() throws {
        let harness = try LoggerHarness()
        harness.logger.write("BLE SCANNING")
        harness.logger.write("BLE SCANNING")
        let event = try #require(DiagnosticEvent(
            component: "remote", action: "connection", phase: "completed",
            result: "connected", reason: "ready", source: "bluetooth", remoteModelFamily: "xiaomi"
        ))
        harness.logger.record(event)
        harness.logger.write("BLE SCANNING")
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count == 4)
        #expect(lines[1].contains("repeat_count=1"))
        #expect(lines[2].contains(event.canonicalLine))
        #expect(lines[3].hasSuffix("BLE SCANNING\n"))
    }

    @Test func observationEvictionPreservesPendingCounts() throws {
        let harness = try LoggerHarness()
        for generation in 1...40 {
            let message = "BLE CENTRAL state=5 lifecycle=scanning(\(generation)) generation=\(generation)"
            harness.logger.write(message)
            harness.logger.write(message)
        }
        harness.logger.flush()
        let lines = try harness.allLines()
        #expect(lines.count == 80)
        #expect(lines.filter { $0.contains("aggregation=discovery_observation repeat_count=1") }.count == 40)
    }

    @Test func retentionMovesOnlyVerifiedInactiveLogsAndReportsBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let stale = root.appendingPathComponent("clickmic-2026-01-01-session-ABCDEF01.log")
        let unrelated = root.appendingPathComponent("unrelated.log")
        let active = root.appendingPathComponent("clickmic-2026-01-02-session-ABCDEF02.log")
        let live = AppLogger(logURL: active)
        live.write("ALIVE"); live.flush()
        try Data(repeating: 1, count: 1500).write(to: stale)
        try Data(repeating: 2, count: 1500).write(to: unrelated)
        let retired = root.appendingPathComponent("recoverable", isDirectory: true)
        try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
        let newLog = root.appendingPathComponent("clickmic-2026-01-03-session-ABCDEF03.log")
        let logger = AppLogger(logURL: newLog, maximumFileSize: 1024,
            retirementHandler: { url in try FileManager.default.moveItem(at: url,
                to: retired.appendingPathComponent(url.lastPathComponent)) },
            maximumDirectorySize: 1800)
        logger.write("NEW"); logger.flush()
        #expect(FileManager.default.fileExists(atPath: retired.appendingPathComponent(stale.lastPathComponent).path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: active.path))
        live.write("STILL_ALIVE"); live.flush()
        #expect(try Data(contentsOf: active).count > 118)
    }

    @Test func failedWriteRecoversInNewSegmentAndReportsGap() throws {
        let harness = try LoggerHarness()
        let saved = harness.logURL.appendingPathExtension("saved")
        try FileManager.default.moveItem(at: harness.logURL, to: saved)
        try FileManager.default.createDirectory(at: harness.logURL, withIntermediateDirectories: false)
        harness.logger.write("FLOW phase=failed_write")
        harness.logger.flush()
        harness.logger.write("FLOW phase=recovered")
        harness.logger.flush()
        let newSegment = harness.logURL.deletingPathExtension().appendingPathExtension("part-1.log")
        let lines = try harness.lines(at: newSegment)
        #expect(lines.contains { $0.contains("seq=0 FLOW phase=recovered") })
        #expect(lines.contains { $0.contains("LOG GAP phase=recovered lost_record_count=1") })
        #expect(harness.failures.contains { $0.contains("log_write_failed") })
    }

    @Test func smallFilesAreAlsoBoundedByFileCount() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let retired = root.appendingPathComponent("recoverable", isDirectory: true)
        try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
        for index in 0..<6 {
            let name = String(format: "clickmic-2026-10-15-session-%08X.log", index)
            try Data([1]).write(to: root.appendingPathComponent(name))
        }
        let logger = AppLogger(logURL: root.appendingPathComponent("clickmic-2026-10-15-session-ABCDEF99.log"),
            archiveCount: 1, retirementHandler: { url in
                try FileManager.default.moveItem(at: url, to: retired.appendingPathComponent(url.lastPathComponent))
            })
        logger.write("START"); logger.flush()
        let remaining = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "log" }
        #expect(remaining.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(at: retired, includingPropertiesForKeys: nil).count == 5)
    }

    @Test func errorFieldsUseStableDomainAndNumericCode() {
        let error = NSError(domain: "com.example failure\n", code: -17)

        #expect(AppLogger.errorFields(error) ==
            "error_domain=com.example_failure_ error_code=-17")
        #expect(AppLogger.optionalErrorFields(nil) ==
            "error_domain=none error_code=0")
        #expect(AppLogger.errorFields(domain: "os status", code: -50) ==
            "error_domain=os_status error_code=-50")
    }

    @Test func sharedLoggerIsDisabledForXCTestProcesses() {
        #expect(!AppLogger.shouldEnableSharedLogging(
            arguments: ["/tmp/RemoteMicPackageTests.xctest/Contents/MacOS/RemoteMicPackageTests"],
            environment: [:]
        ))
        #expect(!AppLogger.shouldEnableSharedLogging(
            arguments: ["/tmp/RemoteMicPackageTests"],
            environment: ["XCTestConfigurationFilePath": "/tmp/test-configuration"]
        ))
    }
}

private final class LoggerHarness {
    let logURL: URL
    let logger: AppLogger
    private let failureBox = FailureBox()
    var failures: [String] { failureBox.values }

    init(
        metadata: AppLogger.Metadata = AppLogger.Metadata(
            processID: 4242,
            version: "1.9 beta",
            build: "121 rc"
        ),
        maximumFileSize: UInt64 = AppLogger.defaultMaximumFileSize,
        now: @escaping () -> Date = { Date(timeIntervalSinceReferenceDate: 0) }
    ) throws {
        let fileManager = FileManager.default
        let rootURL = fileManager.temporaryDirectory
            .appendingPathComponent("ClickMicAppLoggerTests-\(UUID().uuidString)", isDirectory: true)
        logURL = rootURL.appendingPathComponent("runtime.log")
        logger = AppLogger(
            logURL: logURL,
            metadata: metadata,
            maximumFileSize: maximumFileSize,
            now: now,
            reportFailure: { [failureBox] message in failureBox.values.append(message) }
        )
    }

    func segmentURLs() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: logURL.deletingLastPathComponent(),
            includingPropertiesForKeys: nil).filter { $0.pathExtension == "log" }.sorted { $0.path < $1.path }
    }

    func allLines() throws -> [String] {
        try segmentURLs().flatMap { try lines(at: $0) }
    }

    /// Every line keeps its line break, as in the file.
    func lines(at url: URL? = nil) throws -> [String] {
        try String(contentsOf: url ?? logURL, encoding: .utf8)
            .split(separator: "\n").map { $0 + "\n" }
    }
}

private final class FailureBox {
    var values: [String] = []
}
