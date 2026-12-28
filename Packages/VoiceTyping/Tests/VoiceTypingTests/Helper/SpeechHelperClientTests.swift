import Foundation
import Testing
@testable import VoiceTyping

@Suite struct SpeechHelperClientTests {
    @Test func aModelIsLoadedOnceForEveryoneWhoNeedsIt() async throws {
        let client = FakeHelper.client()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { try await client.load(FakeHelper.model("a")) } }
            for _ in 0..<5 { group.addTask { _ = try await client.report() } }
            try await group.waitForAll()
        }
        #expect(try await client.report().history == ["load a"])
    }

    @Test func theModelThatWasNotUsedForTheLongestTimeIsDropped() async throws {
        let client = FakeHelper.client()
        for name in ["a", "b", "c", "a", "d"] { try await client.load(FakeHelper.model(name)) }
        #expect(try await client.report(model: "a").history == ["load a", "load b", "load c", "unload b", "load d"])
        // It comes back when it is needed.
        #expect(try await client.report(model: "b").history.suffix(2) == ["unload c", "load b"])
    }

    @Test func smallModelsDoNotCount() async throws {
        let client = FakeHelper.client()
        try await client.load(FakeHelper.model("detector", isSmall: true))
        for name in ["a", "b", "c"] { try await client.load(FakeHelper.model(name)) }
        #expect(try await client.report().history == ["load detector", "load a", "load b", "load c"])
        try await client.load(FakeHelper.model("d"))
        #expect(try await client.report(model: "d").history.suffix(2) == ["unload b", "load d"])
    }

    @Test func aModelInUseIsNotDropped() async throws {
        let client = FakeHelper.client()
        let live = try await client.startLive(language: "en", hotWords: [], model: FakeHelper.model("a"))
        for name in ["b", "c", "d"] { try await client.load(FakeHelper.model(name)) }
        #expect(try await client.report(model: "d").history == ["load a", "load b", "load c", "unload b", "load d"])
        live.finish()
        for try await _ in live.updates {}
        // Free again. The release comes a moment after the end of the stream.
        #expect(await FakeHelper.eventually {
            _ = try? await client.load(FakeHelper.model("c"))
            _ = try? await client.load(FakeHelper.model("d"))
            _ = try? await client.load(FakeHelper.model("b"))
            return (try? await client.report(model: "d").history.contains("unload a")) == true
        })
    }

    @Test func aModelThatCannotBeLoadedIsTriedAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("model")
        let model = SpeechHelperClient.Model(name: "a", files: ["asr": file])
        let client = FakeHelper.client()
        await #expect(throws: SpeechEngineError.failed("load_failed: A file is missing")) {
            try await client.load(model)
        }
        try Data().write(to: file)
        try await client.load(model)
    }

    @Test func aCallThatComesDuringTheEndGetsANewHelper() async throws {
        let client = FakeHelper.client()
        for _ in 0..<10 {
            let old = try await client.report()
            async let end: Void = client.stop()
            await Task.yield()
            #expect(try await client.report(model: "b").pid != old.pid)
            await end
        }
    }
}
