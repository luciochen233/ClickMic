//! The JSON that the protocol needs, so that the helper has no outside packages.

use std::fmt;

/// Deeper nesting is refused: it would use up the stack.
const MAX_DEPTH: usize = 32;

#[derive(Clone, Debug, PartialEq)]
pub enum Json {
    Null,
    Bool(bool),
    /// As it was written, so that large numbers come back unchanged.
    Number(String),
    Text(String),
    List(Vec<Json>),
    Object(Vec<(String, Json)>),
}

impl Json {
    /// The error never quotes the input: it can hold hot words.
    pub fn parse(bytes: &[u8]) -> Result<Json, &'static str> {
        let text = std::str::from_utf8(bytes).map_err(|_| "the JSON is not UTF-8")?;
        let mut reader = Reader { text, at: 0 };
        let value = reader.value(0)?;
        reader.skip_space();
        if reader.at == text.len() { Ok(value) } else { Err("there is something after the JSON") }
    }

    /// The value of a field. If a name is there twice, the last one counts.
    pub fn get(&self, name: &str) -> Option<&Json> {
        match self {
            Json::Object(fields) => fields.iter().rev().find(|(n, _)| n == name).map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn text(&self) -> Option<&str> {
        if let Json::Text(text) = self { Some(text) } else { None }
    }

    pub fn whole_number(&self) -> Option<u64> {
        if let Json::Number(number) = self { number.parse().ok() } else { None }
    }

    pub fn list(&self) -> Option<&[Json]> {
        if let Json::List(items) = self { Some(items) } else { None }
    }
}

impl From<bool> for Json {
    fn from(value: bool) -> Json {
        Json::Bool(value)
    }
}

impl From<u64> for Json {
    fn from(value: u64) -> Json {
        Json::Number(value.to_string())
    }
}

impl From<&str> for Json {
    fn from(value: &str) -> Json {
        Json::Text(value.into())
    }
}

impl From<String> for Json {
    fn from(value: String) -> Json {
        Json::Text(value)
    }
}

impl<T: Into<Json>> From<Option<T>> for Json {
    fn from(value: Option<T>) -> Json {
        value.map_or(Json::Null, Into::into)
    }
}

/// An object in the order given.
pub fn object<const N: usize>(fields: [(&str, Json); N]) -> Json {
    Json::Object(fields.into_iter().map(|(name, value)| (name.into(), value)).collect())
}

/// Written on one line.
impl fmt::Display for Json {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Json::Null => f.write_str("null"),
            Json::Bool(value) => write!(f, "{value}"),
            Json::Number(number) => f.write_str(number),
            Json::Text(text) => write_text(text, f),
            Json::List(items) => {
                f.write_str("[")?;
                for (i, item) in items.iter().enumerate() {
                    write!(f, "{}{item}", if i > 0 { "," } else { "" })?;
                }
                f.write_str("]")
            }
            Json::Object(fields) => {
                f.write_str("{")?;
                for (i, (name, value)) in fields.iter().enumerate() {
                    f.write_str(if i > 0 { "," } else { "" })?;
                    write_text(name, f)?;
                    write!(f, ":{value}")?;
                }
                f.write_str("}")
            }
        }
    }
}

fn write_text(text: &str, f: &mut fmt::Formatter<'_>) -> fmt::Result {
    use fmt::Write;
    f.write_char('"')?;
    for c in text.chars() {
        match c {
            '"' => f.write_str("\\\"")?,
            '\\' => f.write_str("\\\\")?,
            '\n' => f.write_str("\\n")?,
            '\r' => f.write_str("\\r")?,
            '\t' => f.write_str("\\t")?,
            // Some readers also end a line at the last three.
            '\0'..='\u{1f}' | '\u{7f}' | '\u{85}' | '\u{2028}' | '\u{2029}' => write!(f, "\\u{:04x}", c as u32)?,
            c => f.write_char(c)?,
        }
    }
    f.write_char('"')
}

struct Reader<'a> {
    text: &'a str,
    at: usize,
}

impl Reader<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    fn skip_space(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.at += 1;
        }
    }

    /// Skips spaces and then `byte`, if it is there.
    fn take(&mut self, byte: u8) -> bool {
        self.skip_space();
        let found = self.peek() == Some(byte);
        self.at += found as usize;
        found
    }

    fn word(&mut self, word: &str, value: Json) -> Result<Json, &'static str> {
        if !self.text[self.at..].starts_with(word) {
            return Err("unknown value in the JSON");
        }
        self.at += word.len();
        Ok(value)
    }

    fn value(&mut self, depth: usize) -> Result<Json, &'static str> {
        if depth > MAX_DEPTH {
            return Err("the JSON is nested too deeply");
        }
        self.skip_space();
        match self.peek() {
            Some(b'{') => self.object(depth),
            Some(b'[') => self.list(depth),
            Some(b'"') => self.string().map(Json::Text),
            Some(b't') => self.word("true", Json::Bool(true)),
            Some(b'f') => self.word("false", Json::Bool(false)),
            Some(b'n') => self.word("null", Json::Null),
            Some(b'-' | b'0'..=b'9') => self.number(),
            Some(_) => Err("unknown value in the JSON"),
            None => Err("the JSON ends too early"),
        }
    }

    fn object(&mut self, depth: usize) -> Result<Json, &'static str> {
        self.at += 1;
        let mut fields = Vec::new();
        if self.take(b'}') {
            return Ok(Json::Object(fields));
        }
        loop {
            self.skip_space();
            if self.peek() != Some(b'"') {
                return Err("a name is missing in the JSON");
            }
            let name = self.string()?;
            if !self.take(b':') {
                return Err("a colon is missing in the JSON");
            }
            fields.push((name, self.value(depth + 1)?));
            if self.take(b'}') {
                return Ok(Json::Object(fields));
            }
            if !self.take(b',') {
                return Err("a comma is missing in the JSON");
            }
        }
    }

    fn list(&mut self, depth: usize) -> Result<Json, &'static str> {
        self.at += 1;
        let mut items = Vec::new();
        if self.take(b']') {
            return Ok(Json::List(items));
        }
        loop {
            items.push(self.value(depth + 1)?);
            if self.take(b']') {
                return Ok(Json::List(items));
            }
            if !self.take(b',') {
                return Err("a comma is missing in the JSON");
            }
        }
    }

    fn digits(&mut self) -> usize {
        let start = self.at;
        while matches!(self.peek(), Some(b'0'..=b'9')) {
            self.at += 1;
        }
        self.at - start
    }

    fn number(&mut self) -> Result<Json, &'static str> {
        let wrong = "a number in the JSON is wrong";
        let start = self.at;
        self.at += (self.peek() == Some(b'-')) as usize;
        let first = self.at;
        let digits = self.digits();
        if digits == 0 || (digits > 1 && self.text.as_bytes()[first] == b'0') {
            return Err(wrong);
        }
        if self.peek() == Some(b'.') {
            self.at += 1;
            if self.digits() == 0 {
                return Err(wrong);
            }
        }
        if matches!(self.peek(), Some(b'e' | b'E')) {
            self.at += 1;
            self.at += matches!(self.peek(), Some(b'+' | b'-')) as usize;
            if self.digits() == 0 {
                return Err(wrong);
            }
        }
        Ok(Json::Number(self.text[start..self.at].into()))
    }

    fn string(&mut self) -> Result<String, &'static str> {
        self.at += 1;
        let mut out = String::new();
        loop {
            let rest = &self.text[self.at..];
            let end = rest.find(|c: char| c == '"' || c == '\\' || c < ' ').ok_or("a text in the JSON has no end")?;
            out.push_str(&rest[..end]);
            self.at += end + 1;
            match rest.as_bytes()[end] {
                b'"' => return Ok(out),
                b'\\' => out.push(self.escape()?),
                _ => return Err("a text in the JSON has a control character"),
            }
        }
    }

    fn escape(&mut self) -> Result<char, &'static str> {
        let kind = self.peek().ok_or("a text in the JSON has no end")?;
        self.at += 1;
        Ok(match kind {
            b'"' | b'\\' | b'/' => kind as char,
            b'b' => '\u{8}',
            b'f' => '\u{c}',
            b'n' => '\n',
            b'r' => '\r',
            b't' => '\t',
            b'u' => self.unicode()?,
            _ => return Err("unknown escape in the JSON"),
        })
    }

    /// The character of `\uXXXX`, or of two of them that make a pair. Half a pair is not a character: it becomes U+FFFD.
    fn unicode(&mut self) -> Result<char, &'static str> {
        let high = self.hex()?;
        if (0xD800..0xDC00).contains(&high) && self.text[self.at..].starts_with("\\u") {
            let after_high = self.at;
            self.at += 2;
            let low = self.hex()?;
            if (0xDC00..0xE000).contains(&low) {
                let code = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
                return Ok(char::from_u32(code).unwrap_or(char::REPLACEMENT_CHARACTER));
            }
            self.at = after_high;
        }
        Ok(char::from_u32(high).unwrap_or(char::REPLACEMENT_CHARACTER))
    }

    fn hex(&mut self) -> Result<u32, &'static str> {
        let digits = self.text.as_bytes().get(self.at..self.at + 4).ok_or("a text in the JSON has no end")?;
        let mut code = 0;
        for &digit in digits {
            code = code * 16 + (digit as char).to_digit(16).ok_or("unknown escape in the JSON")?;
        }
        self.at += 4;
        Ok(code)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(json: &str) -> Result<String, &'static str> {
        Json::parse(json.as_bytes()).map(|value| value.text().expect("a text").to_string())
    }

    #[test]
    fn reads_a_request() {
        let json = Json::parse(br#" {"op":"load", "id": 12,"files":{"asr":"/a b/zh.tzf"},"hotWords":["ClickMic","x"],"threads":4,"no":null,"yes":true} "#).unwrap();
        assert_eq!(json.get("op").and_then(Json::text), Some("load"));
        assert_eq!(json.get("id").and_then(Json::whole_number), Some(12));
        assert_eq!(json.get("files").and_then(|f| f.get("asr")).and_then(Json::text), Some("/a b/zh.tzf"));
        assert_eq!(json.get("hotWords").and_then(Json::list).map(<[Json]>::len), Some(2));
        assert_eq!(json.get("no"), Some(&Json::Null));
        assert_eq!(json.get("yes"), Some(&Json::Bool(true)));
        assert_eq!(json.get("missing"), None);
    }

    #[test]
    fn reads_every_escape() {
        assert_eq!(text(r#""\"\\\/\b\f\n\r\t""#).unwrap(), "\"\\/\u{8}\u{c}\n\r\t");
        assert_eq!(text(r#""\u5de7\u9EA6 caf\u00e9""#).unwrap(), "巧麦 café");
        assert_eq!(text(r#""\ud83d\ude00!""#).unwrap(), "😀!");
        assert_eq!(text(r#""直接 😀""#).unwrap(), "直接 😀");
    }

    #[test]
    fn half_a_pair_is_no_character() {
        assert_eq!(text(r#""\ud83d""#).unwrap(), "\u{fffd}");
        assert_eq!(text(r#""\ude00x""#).unwrap(), "\u{fffd}x");
        assert_eq!(text(r#""\ud83dA""#).unwrap(), "\u{fffd}A");
        assert_eq!(text(r#""\ud83d\u0041""#).unwrap(), "\u{fffd}A");
        assert_eq!(text(r#""\ud83d\ud83d\ude00""#).unwrap(), "\u{fffd}😀");
    }

    #[test]
    fn refuses_broken_json() {
        for broken in [
            "", " ", "{", "}", "[1,]", "[1 2]", "{\"a\"}", "{\"a\":}", "{\"a\":1,}", "{a:1}", "{\"a\":1} x", "tru", "nul", "+1",
            "01", "1.", ".5", "1e", "-", "\"", "\"\\", "\"\\x\"", "\"\\u12\"", "\"\\u12g4\"", "\"\\u+123\"", "\"\\ud83d\\u\"", "\"a\nb\"", "'a'",
        ] {
            assert!(Json::parse(broken.as_bytes()).is_err(), "{broken}");
        }
        assert!(Json::parse(b"\"\xff\"").is_err());
        // A character of several bytes right after an escape that is too short.
        assert!(Json::parse("\"\\u12巧麦\"".as_bytes()).is_err());
    }

    #[test]
    fn deep_nesting_is_refused() {
        let nested = |n: usize| "[".repeat(n) + &"]".repeat(n);
        assert!(Json::parse(nested(30).as_bytes()).is_ok());
        assert!(Json::parse("[".repeat(1_000_000).as_bytes()).is_err());
        assert!(Json::parse(nested(100_000).as_bytes()).is_err());
    }

    #[test]
    fn numbers_come_back_unchanged() {
        for number in ["0", "-1", "9007199254740993", "18446744073709551615", "1.50", "-2e+10"] {
            assert_eq!(Json::parse(number.as_bytes()).unwrap().to_string(), number);
        }
        assert_eq!(Json::Number("-1".into()).whole_number(), None);
        assert_eq!(Json::Number("1.5".into()).whole_number(), None);
        assert_eq!(Json::Number("18446744073709551615".into()).whole_number(), Some(u64::MAX));
    }

    #[test]
    fn the_last_of_two_equal_names_counts() {
        assert_eq!(Json::parse(br#"{"a":1,"a":2}"#).unwrap().get("a").and_then(Json::whole_number), Some(2));
    }

    #[test]
    fn writes_one_line_that_can_be_read_again() {
        let nasty = "\"quotes\" \\ 巧麦 😀 \n\r\t\0\u{1}\u{7f}\u{85}\u{2028}\u{2029} end";
        let json = object([
            ("id", 7.into()),
            ("ok", true.into()),
            ("text", nasty.into()),
            ("none", Json::from(None::<bool>)),
            ("list", Json::List(vec!["a".into(), Json::Null])),
        ]);
        let line = json.to_string();
        assert!(line.starts_with(r#"{"id":7,"ok":true,"text":"\"quotes\" \\ 巧麦 😀 \n\r\t\u0000\u0001"#), "{line}");
        assert!(line.ends_with(r#""none":null,"list":["a",null]}"#), "{line}");
        assert!(!line.contains(['\n', '\r', '\u{85}', '\u{2028}', '\u{2029}']));
        assert_eq!(Json::parse(line.as_bytes()).unwrap(), json);
    }
}
