import Foundation
import Testing
import VoiceTyping
@testable import RemoteMic

@Suite("Voice typing preferences")
struct VoiceTypingPreferencesTests {
    private func settings(_ label: String = #function) throws -> (AppSettings, TestUserDefaults) {
        let defaults = try #require(TestUserDefaults(suiteName: "VoiceTypingPreferencesTests.\(label).\(UUID().uuidString)"))
        return (AppSettings(defaults: defaults), defaults)
    }

    private let custom: VoiceTypingPreferences = {
        var value = VoiceTypingPreferences()
        value.engine = .appleSpeech
        value.mode = .recording
        value.languages = [.simplifiedChinese, .english]
        value.pause = 0.5
        value.showsPreview = false
        value.vocabulary = Vocabulary(entries: [VocabularyEntry(word: "ClickMic", misheard: ["click mike"])])
        return value
    }()

    @Test func choicesSurviveARestart() throws {
        let (settings, defaults) = try settings()
        #expect(settings.voiceTyping == VoiceTypingPreferences())
        settings.voiceTyping = custom
        settings.voiceInputTool = .builtIn
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceTyping == custom)
        #expect(reloaded.voiceInputTool == .builtIn)
    }

    @Test func choicesTravelInAnExportedFile() throws {
        let (source, _) = try settings("source")
        source.voiceTyping = custom
        source.voiceInputTool = .builtIn
        let (target, _) = try settings("target")
        try target.importConfiguration(from: source.exportedConfigurationData())
        #expect(target.voiceTyping == custom)
        #expect(target.voiceInputTool == .builtIn)
    }

    @Test func choicesAreInTheCompleteSnapshot() throws {
        let (source, _) = try settings("source")
        source.voiceTyping = custom
        let (target, _) = try settings("target")
        try target.applySettingsSnapshot(source.settingsSnapshot())
        #expect(target.voiceTyping == custom)
    }

    @Test func anOlderFileKeepsTheCurrentChoices() throws {
        let (source, _) = try settings("source")
        var file = try #require(
            JSONSerialization.jsonObject(with: source.exportedConfigurationData()) as? [String: Any]
        )
        #expect(file.removeValue(forKey: "voiceTyping") != nil)
        let (target, _) = try settings("target")
        target.voiceTyping = custom
        try target.importConfiguration(from: JSONSerialization.data(withJSONObject: file))
        #expect(target.voiceTyping == custom)
    }

    @Test func oneBrokenValueDoesNotLoseTheOthers() throws {
        let data = Data(#"{"engine":"tinyasr","mode":"telepathy","languages":["de","de",""],"pause":99,"new":true}"#.utf8)
        let value = try JSONDecoder().decode(VoiceTypingPreferences.self, from: data)
        #expect(value.mode == .live)
        #expect(value.languages == [.german])
        #expect(value.pause == VoiceTypingConfiguration.pauseRange.upperBound)
        #expect(value.showsPreview)
    }

    @Test func theLanguageInUseComesFirst() {
        var choices = VoiceTypingPreferences()
        choices.languages = [.english, .german]
        choices.putFirst(.german)
        #expect(choices.languages == [.german, .english])
        choices.putFirst(.korean)
        #expect(choices.languages == [.korean, .german, .english])
    }

    @Test func chineseIsWrittenAsThePersonIsUsedTo() throws {
        var preferences = VoiceTypingPreferences()
        #expect(preferences.chinese(macLanguages: ["en-US"]) == .simplifiedChinese)
        #expect(preferences.chinese(macLanguages: ["en-US", "zh-TW"]) == .traditionalChinese)
        #expect(preferences.chinese(macLanguages: ["zh-Hant-HK", "zh-Hans"]) == .traditionalChinese)
        #expect(preferences.chinese(macLanguages: ["zh-Hans-CN"]) == .simplifiedChinese)
        preferences.languages = [.english, .traditionalChinese]
        #expect(preferences.chinese(macLanguages: ["zh-Hans-CN"]) == .traditionalChinese)
        preferences.writesTraditionalChinese = false
        #expect(preferences.chinese(macLanguages: ["zh-TW"]) == .simplifiedChinese)
        let copy = try JSONDecoder().decode(VoiceTypingPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(copy == preferences)
    }

    @Test func builtInToolNeedsNoOtherApp() {
        let tool = VoiceInputTool.builtIn
        #expect(tool.onboardingTool == .builtIn)
        #expect(VoiceInputTool.settingsPageTools.first == .builtIn)
        #expect(!tool.requiresFunctionTap)
        #expect(VoiceToolAdapterProfile.profile(for: .builtIn).installationProbe == .none)
    }

    @Test func typingIntoATextFieldNeedsAccessibility() throws {
        let (settings, _) = try settings()
        settings.voiceInputTool = .builtIn
        #expect(settings.needsAccessibility)
    }
}
