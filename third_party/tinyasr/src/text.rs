//! Words out of tokens, and the demo's text touches: sentence ends, capitals, paired quotes.

#[cfg(not(feature = "std"))]
use crate::compat::F64Ext;
use alloc::string::String;
use alloc::vec::Vec;

use crate::model::{LangInfo, Token, Units};

/// A word with the times (s) of its first and last token; `tw`: of its last token with a letter or digit (the model
/// often writes trailing punctuation only once it has heard the pause after it); `lp`: log-probability of the last
/// token; `ts`: each token's byte offset in `w` and time (for units inside a word, [`units`]); `join`: no space before
/// it (a unit inside a word).
#[derive(Clone, Debug, Default)]
pub struct W {
    pub w: String,
    pub t: f64,
    pub te: f64,
    pub tw: f64,
    pub lp: f32,
    pub ts: Vec<(usize, f64)>,
    pub join: bool,
}

/// The model's end-of-utterance token (v5.6): not text.
pub const EOU_TOKEN: u32 = 12;

/// Pieces -> words; "▁" starts a word, punctuation sticks to the word before. `t0`: time of frame 0 (s).
pub fn words(pieces: &[String], tk: &[Token], t0: f64) -> Vec<W> {
    let mut out: Vec<W> = Vec::new();
    for k in tk.iter().filter(|k| k.id != EOU_TOKEN) {
        let p = pieces.get(k.id as usize).map_or("", |s| s.as_str());
        let t = t0 + k.frame as f64 * 0.04;
        match out.last_mut() {
            Some(last) if !p.starts_with('▁') => {
                last.ts.push((last.w.len(), t));
                last.w.push_str(p);
                last.te = t;
                if p.chars().any(char::is_alphanumeric) {
                    last.tw = t;
                }
                last.lp = k.logp;
            }
            _ => out.push(W { w: p.replace('▁', ""), t, te: t, tw: t, lp: k.logp, ts: alloc::vec![(0, t)], join: false }),
        }
    }
    out.retain(|w| !w.w.is_empty());
    out
}

/// A letter of a script written without spaces between words: Thai, Lao, Myanmar, Khmer, and [`wide`] without Hangul.
pub fn unspaced(c: char) -> bool {
    let spaced = matches!(c, '\u{3130}'..='\u{318F}' | '\u{A960}'..='\u{A97F}' | '\u{AC00}'..='\u{D7FF}');
    c.is_alphabetic() && (matches!(c, '\u{0E00}'..='\u{0EFF}' | '\u{1000}'..='\u{109F}' | '\u{1780}'..='\u{17FF}') || wide(c) && !spaced)
}

/// A vowel or tone sign of such a script: written after its consonant, never first.
fn sign(c: char) -> bool {
    matches!(c, '\u{0E30}'..='\u{0E3A}' | '\u{0E45}'..='\u{0E4E}' | '\u{0EB0}'..='\u{0EBD}' | '\u{0EC6}'..='\u{0ECE}'
        | '\u{102B}'..='\u{103E}' | '\u{1056}'..='\u{1059}' | '\u{105E}'..='\u{1060}' | '\u{1062}'..='\u{1064}'
        | '\u{1067}'..='\u{106D}' | '\u{1071}'..='\u{1074}' | '\u{1082}'..='\u{108D}' | '\u{17B4}'..='\u{17D3}')
}

/// The words that start at `t0` (s) or later: what is left of a re-decode without its left context. In a script
/// written without spaces a "word" can be a whole phrase that starts in the left context and goes on after it: that
/// one is cut at its first token from `t0` on, instead of being dropped with everything it says after `t0`.
pub fn since(ws: Vec<W>, t0: f64) -> Vec<W> {
    let cut = |w: W| {
        if w.t >= t0 {
            return Some(w);
        }
        let &(b, t) = w.ts.iter().find(|&&(b, t)| {
            let (p, c) = (w.w[..b].chars().next_back(), w.w[b..].chars().next());
            t >= t0
                && c.is_some_and(|c| c.is_alphanumeric() && !sign(c) && (unspaced(c) || p.is_some_and(unspaced)))
                && p != Some('\u{17D2}') // a Khmer subscript follows
        })?;
        let ts = w.ts.iter().filter(|x| x.0 >= b).map(|x| (x.0 - b, x.1)).collect();
        Some(W { w: w.w[b..].into(), t, ts, join: true, ..w })
    };
    ws.into_iter().filter_map(cut).collect()
}

/// Without spaces, the model writes several sentences as one "word", which can then not be cut anywhere. This makes a word
/// of each part that ends in one of the language's own marks ("lang.K.ends", "lang.K.trim"); other languages stay as
/// they are.
pub fn clauses(ws: Vec<W>, lang: &LangInfo) -> Vec<W> {
    if lang.ends.is_empty() {
        return ws;
    }
    let mark = |c: char| lang.ends.contains(c) || lang.trim.contains(c);
    let mut out = Vec::with_capacity(ws.len());
    for w in ws {
        let mut cuts: Vec<usize> = w.w.char_indices().zip(w.w.chars().skip(1)).filter(|&((_, a), b)| mark(a) && b.is_alphanumeric()).map(|((i, a), _)| i + a.len_utf8()).collect();
        if cuts.is_empty() {
            out.push(w);
            continue;
        }
        cuts.push(w.w.len());
        let time = |b: usize| w.ts.iter().rev().find(|x| x.0 <= b).map_or(w.t, |x| x.1);
        let mut a = 0;
        for b in cuts {
            let text = &w.w[a..b];
            let last = |f: fn(char) -> bool| text.char_indices().rev().find(|&(_, c)| f(c)).map_or(a, |(i, _)| a + i);
            let ts = core::iter::once((0, time(a))).chain(w.ts.iter().filter(|x| x.0 > a && x.0 < b).map(|x| (x.0 - a, x.1))).collect();
            out.push(W { w: text.into(), t: time(a), te: time(last(|_| true)), tw: time(last(char::is_alphanumeric)), lp: w.lp, ts, join: a > 0 || w.join });
            a = b;
        }
    }
    out
}

/// How much earlier than the cut a re-decode can time the word after it (s).
const EARLY: f64 = 0.25;

/// [`since`] the cut at `t0`, with the first word after the cut also if this re-decode times it a little earlier than
/// the one that made the cut. `frozen`: the last words before the cut (end s, [`norm`]); such a word starts after them
/// and is none of them.
pub fn after_cut(ws: Vec<W>, t0: f64, frozen: &[(f64, String)]) -> Vec<W> {
    let early = |w: &&W| {
        w.t < t0 && w.t >= t0 - EARLY && frozen.last().is_some_and(|(te, _)| w.t > *te) && {
            let w = norm(&w.w);
            !w.is_empty() && frozen.iter().all(|(_, f)| *f != w)
        }
    };
    let from = ws.iter().find(early).map_or(t0, |w| w.t);
    since(ws, from)
}

/// Timed units inside words, as the model file says for the language ([`Units`]): whole words; one per character
/// (Chinese: [`char_units`]); or Khmer syllables. Khmer writes no spaces inside a phrase, so a "word" can be a whole
/// phrase: split each word with Khmer letters into syllables, each timed by the tokens it falls in. First clusters (a consonant or independent vowel with its coeng
/// subscripts and signs; ៗ ។ and closing punctuation stay with the cluster before; a Latin or digit run is one unit),
/// then, from the right, a bare consonant cluster (no vowel sign, no subscript) becomes the final consonant of the
/// syllable before it when that one has none yet: ម|ក|ដ|ល់ -> មក|ដល់, ម្ម|ក|រ -> ម្ម|ករ. Units after the first of a
/// word have `join` (no space before). Other words pass unchanged.
pub fn units(ws: Vec<W>, mode: Units) -> Vec<W> {
    match mode {
        Units::Word => ws,
        Units::Char => {
            let mut out = Vec::with_capacity(ws.len());
            for w in ws {
                if w.w.chars().any(wide) { char_units(w, &mut out) } else { out.push(w) }
            }
            out
        }
        Units::Khmer => khmer_units(ws),
    }
}

/// Khmer syllables (see [`units`]).
fn khmer_units(ws: Vec<W>) -> Vec<W> {
    let khmer = |c: char| ('\u{1780}'..='\u{17FF}').contains(&c);
    let latin = |c: char| c.is_ascii_alphanumeric() || c.is_alphabetic() && !khmer(c);
    let mut out = Vec::with_capacity(ws.len());
    for w in ws {
        if !w.w.chars().any(khmer) {
            out.push(w);
            continue;
        }
        let ch: Vec<(usize, char)> = w.w.char_indices().collect();
        // clusters: [start, end) char ranges
        let mut cl: Vec<(usize, usize)> = Vec::new();
        let mut a = 0;
        for i in 1..=ch.len() {
            let new = i == ch.len() || {
                let (c, p) = (ch[i].1, ch[i - 1].1);
                p != '\u{17D2}'
                    && match c {
                        '\u{1780}'..='\u{17B3}' => true,
                        c if latin(c) => !(latin(p) || matches!(p, '.' | ',' | ':' | '\'' | '-')),
                        '«' | '(' | '"' | '“' => true,
                        _ => false,
                    }
            };
            if new {
                cl.push((a, i));
                a = i;
            }
        }
        // a bare consonant: one consonant and only non-vowel signs (់ ៍ ...), no coeng, no vowel sign
        let bare = |(x, y): (usize, usize)| {
            ('\u{1780}'..='\u{17A2}').contains(&ch[x].1)
                && ch[x + 1..y].iter().all(|&(_, c)| matches!(c, '\u{17C9}'..='\u{17D1}' | '\u{17D3}' | '\u{17DD}'))
        };
        let has = |(x, y): (usize, usize), c: char| ch[x..y].iter().any(|&(_, d)| d == c);
        // a cluster with the bantoc ់ is itself a final: it takes none
        let mut fin: Vec<bool> = cl.iter().map(|&r| has(r, '\u{17CB}')).collect();
        let mut keep = vec![true; cl.len()];
        for i in (1..cl.len()).rev() {
            // before a subscript cluster, between two vowel-less consonants, a bare consonant starts its own syllable
            // (រោង|ច|ក្រ); after a written vowel it is the final (ពឹង|ផ្អែក); with the bantoc ់ it is always a final
            let before_sub = cl.get(i + 1).is_some_and(|&r| keep[i + 1] && has(r, '\u{17D2}'));
            let own = before_sub && bare(cl[i - 1]) && !has(cl[i], '\u{17CB}');
            if keep[i] && bare(cl[i]) && !own && !fin[i - 1] && khmer(ch[cl[i - 1].1 - 1].1) && !matches!(ch[cl[i - 1].1 - 1].1, '\u{17D4}'..='\u{17DC}') {
                cl[i - 1].1 = cl[i].1; // the final consonant of the syllable before
                fin[i - 1] = true;
                keep[i] = false;
            }
        }
        let time = |bt: usize| w.ts.iter().rev().find(|(o, _)| *o <= bt).map_or(w.t, |x| x.1);
        for (k, &(x, y)) in cl.iter().enumerate().filter(|(i, _)| keep[*i]) {
            let (b0, b1) = (ch[x].0, ch[y - 1].0);
            let end = if y < ch.len() { ch[y].0 } else { w.w.len() };
            let (t, te) = (time(b0), time(b1));
            out.push(W { w: w.w[b0..end].into(), t, te, tw: te, lp: w.lp, ts: alloc::vec![(0, t)], join: k > 0 || w.join });
        }
    }
    out
}

/// A letter of a script written without spaces, one unit per character (CJK ideographs, kana and later blocks).
fn wide(c: char) -> bool {
    c >= '\u{2E80}' && c.is_alphabetic()
}

/// No spaces (Chinese, [`Units::Char`]): each character is a unit, timed by the token it falls in; a run of other
/// letters or digits (with . , : % inside or after it) is one unit; punctuation stays with the unit before, an opening
/// quote or bracket goes with the unit after. Units after the first of a word have `join`.
fn char_units(w: W, out: &mut Vec<W>) {
    let ch: Vec<(usize, char)> = w.w.char_indices().collect();
    let run = |c: char| c.is_alphanumeric() && !wide(c);
    let opening = |c: char| matches!(c, '«' | '“' | '「' | '『' | '《' | '(' | '（' | '"');
    let mut cl: Vec<(usize, usize)> = Vec::new();
    let mut a = 0;
    for i in 1..=ch.len() {
        let new = i == ch.len() || {
            let (c, p) = (ch[i].1, ch[i - 1].1);
            !opening(p)
                && (wide(c) || opening(c) || run(c) && !(run(p) || matches!(p, '.' | ',' | ':' | '\'' | '-' | '%')))
        };
        if new {
            cl.push((a, i));
            a = i;
        }
    }
    let time = |bt: usize| w.ts.iter().rev().find(|(o, _)| *o <= bt).map_or(w.t, |x| x.1);
    for (k, &(x, y)) in cl.iter().enumerate() {
        let (b0, b1) = (ch[x].0, ch[y - 1].0);
        let end = if y < ch.len() { ch[y].0 } else { w.w.len() };
        let (t, te) = (time(b0), time(b1));
        out.push(W { w: w.w[b0..end].into(), t, te, tw: te, lp: w.lp, ts: alloc::vec![(0, t)], join: k > 0 || w.join });
    }
}

/// Word times (s) for the output, from emission times. A transducer writes a word as its sound ends, not as it begins
/// (its first emission is ~0.2–0.4 s after the word's start): so a word ends at its last emission and begins where the
/// previous word ended (`from` for the first), with the unvoiced frames at both ends cut off — a word after a pause
/// begins where the speech does. `voiced(frame)`: the VAD flag of a 40 ms frame, None when not known (kept).
pub fn spans(ws: &[W], mut from: f64, voiced: impl Fn(i64) -> Option<bool>) -> Vec<(f32, f32)> {
    let lag = lag();
    let mut out: Vec<(i64, i64)> = Vec::with_capacity(ws.len());
    for w in ws {
        // the emissions, moved back by the model's delay; never before the previous word
        let a0 = (((w.t - lag) / 0.04).round() as i64).max((from / 0.04).round() as i64);
        let mut b = ((w.tw.max(w.t) + 0.04 - lag) / 0.04).round() as i64;
        let mut a = a0;
        b = b.max(a + 1);
        #[cfg(feature = "std")]
        if std::env::var("TINYASR_NOTRIM").is_ok() {
            out.push((a, b));
            from = b as f64 * 0.04;
            continue;
        }
        while b - a > 1 && voiced(a) == Some(false) {
            a += 1;
        }
        while b - a > 1 && voiced(b - 1) == Some(false) {
            b -= 1;
        }
        out.push((a, b));
        from = b as f64 * 0.04;
    }
    // words a short gap apart touch (no flicker between them in a highlight)
    for i in 1..out.len() {
        if out[i].0 - out[i - 1].1 <= 3 {
            out[i - 1].1 = out[i].0;
        }
    }
    out.into_iter().map(|(a, b)| ((a as f64 * 0.04) as f32, (b as f64 * 0.04) as f32)).collect()
}

#[cfg(feature = "std")]
fn lag() -> f64 {
    std::env::var("TINYASR_LAG").ok().and_then(|v| v.parse().ok()).unwrap_or(LAG)
}
#[cfg(not(feature = "std"))]
fn lag() -> f64 {
    LAG
}

/// The word was decoded from audio that stops at `t` (s), sooner after its sound than the model's delay: its last
/// emission came early, so it counts as written at the audio's end (`spans` then ends it with the speech).
pub fn heard_until(w: &mut W, t: f64) {
    w.tw = w.tw.max(t + lag() - 0.04);
}

/// How late the transducer writes a word after its sound (s): measured on FLEURS against the speech's own starts and ends.
const LAG: f64 = 0.32;

/// Ends a sentence: . ? ! … (Khmer ។, Persian ؟) or one of the language's own ends from the model file
/// ("lang.K.ends", Chinese 。？！), optionally followed by a closing quote.
pub fn is_end(w: &str, lang: &LangInfo) -> bool {
    let w = w.strip_suffix(['"', '»']).unwrap_or(w);
    w.ends_with(['.', '?', '!', '…', '។', '؟']) || w.chars().next_back().is_some_and(|c| lang.ends.contains(c))
}

/// The full stop a sentence gets when the model wrote none (the language's, from the model file).
pub fn end_mark(lang: &crate::model::LangInfo) -> char {
    lang.full_stop
}

/// The quote marks as the language writes them: the model writes « » (two shared tokens), shown as the model file
/// says for the language (Khmer: “ ”).
pub fn show_quotes(w: String, lang: &crate::model::LangInfo) -> String {
    match lang.quotes {
        Some((a, b)) if w.contains(['«', '»']) => w.replace('«', a.encode_utf8(&mut [0; 4])).replace('»', b.encode_utf8(&mut [0; 4])),
        _ => w,
    }
}

/// Without trailing , ; : — – - (Persian ، ؛) or the language's own marks from the model file ("lang.K.trim",
/// Chinese ，、；：).
pub fn trim_trail<'a>(w: &'a str, lang: &LangInfo) -> &'a str {
    w.trim_end_matches(|c: char| matches!(c, ',' | ';' | ':' | '—' | '–' | '-' | '،' | '؛') || lang.trim.contains(c))
}

/// The first letter in upper case (not after a digit: "20th").
pub fn cap(w: &str) -> String {
    match w.char_indices().find(|(_, c)| c.is_alphanumeric()) {
        Some((i, c)) if c.is_alphabetic() => {
            let mut s = String::from(&w[..i]);
            s.extend(c.to_uppercase());
            s.push_str(&w[i + c.len_utf8()..]);
            s
        }
        _ => w.into(),
    }
}

/// Lower case, letters and digits only (to compare words).
pub fn norm(w: &str) -> String {
    w.to_lowercase().chars().filter(|c| c.is_alphanumeric()).collect()
}

/// A frozen sentence keeps only quotes that pair up. The model (v5.6) puts quote marks in the right places but often picks
/// the wrong direction, so the direction comes from the position first: a mark in front of a word opens, one after it
/// closes; then unmatched marks are dropped.
pub fn balance_quotes(ws: Vec<W>) -> Vec<W> {
    let edge = |s: &str, front: bool| -> usize {
        // bytes of the leading (front) or trailing run of non-letters / non-digits
        if front {
            s.char_indices().find(|(_, c)| c.is_alphanumeric()).map_or(s.len(), |(i, _)| i)
        } else {
            s.len() - s.char_indices().rev().find(|(_, c)| c.is_alphanumeric()).map_or(0, |(i, c)| i + c.len_utf8())
        }
    };
    let mut out: Vec<W> = ws
        .into_iter()
        .map(|mut w| {
            let n = edge(&w.w, true);
            w.w = crate::compat::cat2(&w.w[..n].replace('»', "«"), &w.w[n..]);
            let n = w.w.len() - edge(&w.w, false);
            w.w = crate::compat::cat2(&w.w[..n], &w.w[n..].replace('«', "»"));
            w
        })
        .collect();
    let mut open = Vec::new();
    for (i, w) in out.iter_mut().enumerate() {
        let mut t = String::new();
        for c in w.w.chars() {
            match c {
                '«' => {
                    open.push(i);
                    t.push(c);
                }
                '»' => {
                    if open.pop().is_some() {
                        t.push(c);
                    }
                }
                c => t.push(c),
            }
        }
        w.w = t;
    }
    for i in open {
        if let Some(k) = out[i].w.rfind('«') {
            out[i].w.replace_range(k..k + '«'.len_utf8(), "");
        }
    }
    out.retain(|w| !w.w.is_empty());
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bq(s: &str) -> String {
        let ws = s.split(' ').map(|w| W { w: w.into(), ..W::default() }).collect();
        balance_quotes(ws).iter().map(|w| w.w.as_str()).collect::<Vec<_>>().join(" ")
    }

    #[test]
    fn since_cuts_an_unspaced_phrase() {
        // token starts at 1.0, 1.6, 2.0 s
        let w = |p: [&str; 3]| W {
            w: p.concat(), t: 1.0, te: 2.0, tw: 2.0,
            ts: alloc::vec![(0, 1.0), (p[0].len(), 1.6), (p[0].len() + p[1].len(), 2.0)], ..W::default()
        };
        let left = |p, t0| since(alloc::vec![w(p)], t0).pop().map(|w| (w.w, w.t, w.join));
        // the phrase goes on after the cut: only what was said before it goes
        assert_eq!(left(["แล้ว", "ลูก", "เห็บ"], 1.5), Some(("ลูกเห็บ".into(), 1.6, true)));
        assert_eq!(left(["我", "哋", "去"], 1.9), Some(("去".into(), 2.0, true)));
        // whole, or all of it before the cut
        assert_eq!(left(["我", "哋", "去"], 0.9), Some(("我哋去".into(), 1.0, false)));
        assert_eq!(left(["我", "哋", "去"], 2.1), None);
        // never starts with a vowel sign or punctuation
        assert_eq!(left(["ก", "ิน", "ข้าว"], 1.5), Some(("ข้าว".into(), 2.0, true)));
        assert_eq!(left(["我", "哋", "。"], 1.9), None);
        // words written with spaces are dropped whole, as before
        assert_eq!(left(["spa", "zier", "en"], 1.5), None);
        assert_eq!(left(["안", "녕", "하"], 1.5), None);
        // the kept tokens still time the units
        let u = units(since(alloc::vec![w(["我", "哋", "去"])], 1.5), Units::Char);
        assert_eq!(u.iter().map(|w| (w.w.as_str(), w.t)).collect::<Vec<_>>(), [("哋", 1.6), ("去", 2.0)]);
    }

    #[test]
    fn clauses_of_an_unspaced_text() {
        let mut zh = LangInfo::new("zh");
        (zh.ends, zh.trim) = ("。？！".into(), "，、；：".into());
        // one token per character, 0.1 s apart
        let w = |s: &str| W { w: s.into(), t: 0.0, te: 0.1 * (s.chars().count() - 1) as f64, tw: 0.0, ts: s.char_indices().enumerate().map(|(k, (i, _))| (i, 0.1 * k as f64)).collect(), ..W::default() };
        let cut = |s: &str, l: &LangInfo| clauses(alloc::vec![w(s)], l).into_iter().map(|w| (w.w, (w.t * 10.0).round(), (w.te * 10.0).round(), (w.tw * 10.0).round(), w.join)).collect::<Vec<_>>();
        assert_eq!(cut("你好。去，吧！", &zh), [("你好。".into(), 0.0, 2.0, 1.0, false), ("去，".into(), 3.0, 4.0, 3.0, true), ("吧！".into(), 5.0, 6.0, 5.0, true)]);
        assert_eq!(cut("好。»", &zh).len(), 1);
        assert_eq!(cut("好？！走", &zh).len(), 2);
        assert_eq!(cut("你好。去", &LangInfo::new("de")).len(), 1);
        // the parts have the times of their own tokens
        let parts = clauses(alloc::vec![w("你好。去吧")], &zh);
        assert_eq!(parts[1].ts.iter().map(|x| (x.0, (x.1 * 10.0).round())).collect::<Vec<_>>(), [(0, 3.0), (3, 4.0)]);
        assert_eq!(units(parts, Units::Char).iter().map(|w| w.w.as_str()).collect::<Vec<_>>(), ["你", "好。", "去", "吧"]);
    }

    #[test]
    fn after_cut_keeps_a_word_timed_too_early() {
        let words = || [("Wir", 3.9), ("gehen", 4.2), ("spazieren.", 4.6), ("Am", 5.08), ("Nachmittag", 5.4)].map(|(w, t)| W { w: w.into(), t, te: t, ..W::default() }).to_vec();
        let left = |t0, frozen: &[(f64, &str)]| {
            let frozen: Vec<_> = frozen.iter().map(|&(t, w)| (t, w.into())).collect();
            after_cut(words(), t0, &frozen).into_iter().map(|w| w.w).collect::<Vec<_>>().join(" ")
        };
        let frozen = [(3.92, "wir"), (4.24, "gehen"), (4.72, "spazieren")];
        assert_eq!(left(5.1, &frozen), "Am Nachmittag");
        // not without knowing what is frozen, not from far before the cut, and never a frozen word
        assert_eq!(left(5.1, &[]), "Nachmittag");
        assert_eq!(left(5.39, &frozen), "Nachmittag");
        assert_eq!(left(4.7, &[(4.24, "gehen"), (4.52, "spazieren")]), "Am Nachmittag");
        assert_eq!(left(4.7, &frozen), "Am Nachmittag");
    }

    #[test]
    fn quotes() {
        assert_eq!(bq("Проект «Кто сверху"), "Проект Кто сверху");
        assert_eq!(bq("Фильм Одиссея» собрал"), "Фильм Одиссея собрал");
        assert_eq!(bq("фильм »Одиссея« собрал"), "фильм «Одиссея» собрал");
        assert_eq!(bq("«Да», сказал он"), "«Да», сказал он");
        assert_eq!(bq("сказал « да"), "сказал да");
    }

    #[test]
    fn caps() {
        assert_eq!(cap("20th"), "20th");
        assert_eq!(cap("«привет»"), "«Привет»");
        let ru = LangInfo::new("ru");
        assert!(is_end("конец.»", &ru) && is_end("да?", &ru) && !is_end("так,", &ru));
        let mut zh = LangInfo::new("zh");
        zh.ends = "。？！".into();
        zh.trim = "，、；：".into();
        assert!(is_end("好的。", &zh) && !is_end("好的。", &ru) && trim_trail("然后，", &zh) == "然后");
    }
}
