import Foundation
import Testing
import VoiceTyping
@testable import RemoteMic

@Suite struct MicrophoneLevelerTests {
    /// Two seconds of a buzz like a voice, in pieces like those of the remote.
    private func speak(_ peak: Double, to leveler: MicrophoneLeveler) {
        for piece in 0..<133 {
            _ = leveler.process((0..<240).map {
                let time = Double(piece * 240 + $0) / 16_000
                return Int16(peak * (0.6 * sin(2 * .pi * 140 * time) + 0.4 * sin(2 * .pi * 420 * time)))
            })
        }
    }

    @Test func eachMicrophoneKeepsItsGain() throws {
        let leveler = MicrophoneLeveler()
        leveler.start("remote")
        #expect(leveler.firstGain == SoundLeveler.usualGain)
        speak(300, to: leveler)
        #expect(leveler.stop() != nil)
        leveler.start("mac")
        #expect(leveler.firstGain == SoundLeveler.usualGain)
        speak(20_000, to: leveler)
        leveler.stop()
        leveler.start("remote")
        let far = try #require(leveler.firstGain)
        leveler.start("mac")
        let near = try #require(leveler.firstGain)
        #expect(far > SoundLeveler.usualGain && near < 0, "\(far) \(near)")
    }

    @Test func aPressWithoutAWordChangesNothing() {
        let leveler = MicrophoneLeveler()
        leveler.start("remote")
        _ = leveler.process([Int16](repeating: 0, count: 16_000))
        #expect(leveler.stop() == nil)
        leveler.start("remote")
        #expect(leveler.firstGain == SoundLeveler.usualGain)
    }

    @Test func withoutTheAutomaticLevelTheSoundStaysAsItIs() {
        let leveler = MicrophoneLeveler()
        #expect(leveler.firstGain == nil)
        #expect(leveler.process([1, -2, 32_767]) == [1, -2, 32_767])
    }

    @Test func theSwitchIsOnAtFirstAndIsRemembered() throws {
        let defaults = try #require(InMemoryUserDefaults(suiteName: "MicrophoneLevelerTests.\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        #expect(settings.levelsMicrophones)
        settings.levelsMicrophones = false
        #expect(!AppSettings(defaults: defaults).levelsMicrophones)
    }

    @Test func theSwitchMovesToAnotherMac() throws {
        func settings() throws -> AppSettings {
            AppSettings(defaults: try #require(
                InMemoryUserDefaults(suiteName: "MicrophoneLevelerTests.\(UUID().uuidString)")))
        }
        let old = try settings()
        old.levelsMicrophones = false
        let file = try old.exportedConfigurationData()
        let new = try settings()
        try new.importConfiguration(from: file)
        #expect(!new.levelsMicrophones)

        // A file from an earlier ClickMic says nothing about it.
        var json = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
        #expect(json.removeValue(forKey: "levelsMicrophones") != nil)
        try new.importConfiguration(from: JSONSerialization.data(withJSONObject: json))
        #expect(!new.levelsMicrophones)
    }
}
