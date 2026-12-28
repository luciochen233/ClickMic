import Foundation
import Testing
import VoiceTyping

@Suite struct SpeechTypesTests {
    @Test func languagesAreSavedAsPlainText() throws {
        let data = try JSONEncoder().encode([SpeechLanguage.english, .simplifiedChinese])
        #expect(String(decoding: data, as: UTF8.self) == #"["en","zh-Hans"]"#)
        #expect(try JSONDecoder().decode([SpeechLanguage].self, from: data) == [.english, .simplifiedChinese])
    }

    @Test func onlyChineseAndJapaneseHaveNoSpaces() {
        #expect(SpeechLanguage.traditionalChinese.isWrittenWithoutSpaces)
        #expect(SpeechLanguage.japanese.isWrittenWithoutSpaces)
        #expect(!SpeechLanguage.korean.isWrittenWithoutSpaces)
        #expect(!SpeechLanguage.english.isWrittenWithoutSpaces)
    }
}
