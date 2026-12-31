import Foundation
import NaturalLanguage

/// For models that write down whatever is spoken and do not say which language they heard.
enum TextLanguage {
    /// The language a text is in. `chinese` is how Chinese is written.
    static func of(_ text: String, chinese: SpeechLanguage) -> SpeechLanguage? {
        if let asian = asianLanguage(of: text, chinese: chinese) { return asian }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .german, .spanish, .french, .portuguese]
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage else { return nil }
        return found == .portuguese ? .brazilianPortuguese : SpeechLanguage(found.rawValue)
    }

    /// Chinese, Japanese and Korean have characters of their own. A sentence in them often has English words in it,
    /// so it is one of them if it has at least as many of these characters as words in Latin letters.
    private static func asianLanguage(of text: String, chinese: SpeechLanguage) -> SpeechLanguage? {
        var han = 0, kana = 0, hangul = 0, latinWords = 0, inLatinWord = false
        for scalar in text.unicodeScalars {
            var isLatin = false
            switch scalar.value {
            case 0x3041...0x30FF where scalar.properties.isAlphabetic, 0x31F0...0x31FF: kana += 1
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: hangul += 1
            case _ where scalar.properties.isIdeographic: han += 1
            default: isLatin = scalar.properties.isAlphabetic || (inLatinWord && "'’-".unicodeScalars.contains(scalar))
            }
            if isLatin, !inLatinWord { latinWords += 1 }
            inLatinWord = isLatin
        }
        let own = han + kana + hangul
        guard own > 0, own >= latinWords else { return nil }
        if hangul > 0, hangul >= kana { return .korean }
        if kana > 0 { return .japanese }
        return chinese == .traditionalChinese ? .traditionalChinese : .simplifiedChinese
    }
}
