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

/// False if the recognizer heard that the speaker goes on, which it writes as three dots. It writes any other mark at
/// the end only if the sentence is over. None if there is no mark.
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
