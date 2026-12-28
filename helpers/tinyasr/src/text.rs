//! From the recognizer's words to a text.

use tinyasr::Word;

/// Adds words, with a space between two words unless the recognizer or the script does without.
pub fn append(text: &mut String, words: &[Word]) {
    for word in words {
        if let (false, Some(before), Some(after)) = (word.join, text.chars().next_back(), word.text.chars().next())
            && !(is_unspaced(before) && is_unspaced(after))
        {
            text.push(' ');
        }
        text.push_str(&word.text);
    }
}

/// Chinese and Japanese characters and their punctuation. Korean has spaces.
fn is_unspaced(c: char) -> bool {
    matches!(c, '\u{2E80}'..='\u{312F}' | '\u{3190}'..='\u{A4CF}' | '\u{F900}'..='\u{FAFF}' | '\u{FE30}'..='\u{FE4F}' | '\u{FF00}'..='\u{FFEF}' | '\u{20000}'..='\u{3FFFF}')
}

/// For a language pack that hears the end of a sentence: false if the speaker goes on, which the recognizer writes as
/// three dots, true for any other mark that ends a sentence, None if there is none.
pub fn ends_sentence(text: &str) -> Option<bool> {
    let text = text.trim_end_matches(['"', '»', '”', '」', '』']);
    if text.ends_with("...") || text.ends_with('…') {
        return Some(false);
    }
    text.ends_with(['.', '?', '!', '。', '？', '！']).then_some(true)
}

/// Without empty words and single characters, which the recognizer would then hear everywhere.
pub fn usable_hot_words<'a>(words: &[&'a str]) -> Vec<&'a str> {
    words.iter().map(|word| word.trim()).filter(|word| word.chars().count() > 1).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn joined(words: &[(&str, bool)]) -> String {
        let words: Vec<Word> = words.iter().map(|&(text, join)| Word { text: text.into(), start: 0.0, end: 0.0, join }).collect();
        let mut text = String::new();
        append(&mut text, &words[..1]);
        append(&mut text, &words[1..]);
        text
    }

    #[test]
    fn words_have_spaces_where_the_script_has_them() {
        assert_eq!(joined(&[("Good", false), ("morning.", false), ("Yes?", false)]), "Good morning. Yes?");
        assert_eq!(joined(&[("我", false), ("用", true), ("Rust", false), ("写。", false), ("好。", false)]), "我用 Rust 写。好。");
        assert_eq!(joined(&[("会います。", false), ("はい、", false), ("カー", false)]), "会います。はい、カー");
        assert_eq!(joined(&[("네.", false), ("오", false), ("늘", true)]), "네. 오늘");
        assert_eq!(joined(&[("好。", false), ("Rust", false), ("OK", false)]), "好。 Rust OK");
    }

    #[test]
    fn marks_tell_whether_a_sentence_is_over() {
        for (text, ends) in [
            ("", None), ("I think that", None), ("I think that...", Some(false)), ("I think…", Some(false)), ("Well,", None),
            ("Good.", Some(true)), ("Really?", Some(true)), ("好。", Some(true)), ("He said \"no.\"", Some(true)), ("\"So...\"", Some(false)),
        ] {
            assert_eq!(ends_sentence(text), ends, "{text}");
        }
    }

    #[test]
    fn single_characters_are_no_hot_words() {
        assert_eq!(usable_hot_words(&["", " ", "a", " I ", "巧", "巧麦", " Rust "]), ["巧麦", "Rust"]);
    }
}
