//! Handles the messages one after the other with the recognizer.

use std::collections::HashMap;
use std::io::{self, Write};
use std::sync::Arc;

use tinyasr::{DEFAULT_BEAM, Event, Models, Session, Transcription, lid};

use crate::frame::samples;
use crate::json::{Json, object};
use crate::queue::{Message, Queue};
use crate::text::{append, ends_sentence, usable_hot_words};

const PROTOCOL: u64 = 1;
const MAX_THREADS: u64 = 64;

/// How strongly the recognizer expects a hot word, for each of its parts. Measured with 138 recordings that have a rare
/// name or a technical term, in nine languages: without hot words 20 of them are written correctly, with a score of
/// 1.0 47, 1.5 69, 1.7 75, 2.0 80 and 3.0 85. In 993 recordings without any of the 26 hot words, none is written up to
/// 2.0, 10 texts have one at 2.5, and at 3.0 Chinese falls apart. 1.7 keeps some distance from that.
const HOT_WORD_SCORE: f32 = 1.7;

/// Live sound is recognized in steps of half a second, so that a cancelled session stops soon and the text keeps
/// coming while the helper catches up.
const LIVE_STEP: usize = tinyasr::SAMPLE_RATE as usize / 2;

/// The answer to a request that did not work: a code of the protocol, and a message without anything that was said.
struct Failure(&'static str, String);

type Answer = Result<Vec<(&'static str, Json)>, Failure>;

fn bad_request(message: &str) -> Failure {
    Failure("bad_request", message.into())
}

enum Model {
    LanguagePack(Arc<Models>),
    LanguageDetection(Box<lid::Model>),
}

struct Loaded {
    files: Json,
    model: Model,
}

struct Live {
    // Before `_models`, because fields are dropped in this order.
    session: Session<'static>,
    _models: Arc<Models>,
    settled: String,
    open: String,
}

impl Live {
    #[allow(unsafe_code)]
    fn new(models: Arc<Models>, language: &str, hot_words: &[&str]) -> Result<Live, String> {
        // SAFETY: `_models` keeps the models alive and in place until after `session` is gone, and `session` never
        // leaves this struct.
        let borrowed: &'static Models = unsafe { &*Arc::as_ptr(&models) };
        let mut session = Session::new(borrowed, language, Default::default())?;
        session.set_context_phrases(hot_words, HOT_WORD_SCORE);
        Ok(Live { session, _models: models, settled: String::new(), open: String::new() })
    }

    /// Takes in what the recognizer reports. True if the text is different now.
    fn update(&mut self, events: Vec<Event>) -> bool {
        let before = (self.settled.clone(), self.open.clone());
        for event in events {
            match event {
                Event::Commit(words) => {
                    append(&mut self.settled, &words);
                    self.open.clear();
                }
                Event::Replace(words) => {
                    self.settled.clear();
                    append(&mut self.settled, &words);
                }
                Event::Partial { open, tail } => {
                    let mut text = self.settled.clone();
                    append(&mut text, &open);
                    append(&mut text, &tail);
                    self.open = text.split_off(self.settled.len());
                }
                Event::Eou { .. } => {}
            }
        }
        before != (self.settled.clone(), self.open.clone())
    }
}

pub struct Worker<'a, Output: Write> {
    queue: &'a Queue,
    output: Output,
    models: HashMap<String, Loaded>,
    live: HashMap<u64, Live>,
}

impl<'a, Output: Write> Worker<'a, Output> {
    pub fn new(queue: &'a Queue, output: Output) -> Self {
        Worker { queue, output, models: HashMap::new(), live: HashMap::new() }
    }

    /// Fails only if the output is closed.
    pub fn handle(&mut self, message: Message) -> io::Result<()> {
        match message {
            Message::Unreadable(reason) => self.answer(Json::Null, Err(bad_request(reason))),
            Message::Audio { session, sound } => self.audio(session, &sound),
            Message::Cancel { session } => {
                self.live.remove(&session);
                Ok(())
            }
            Message::Request { op, fields, sound } => {
                let Some(id @ Json::Number(_)) = fields.get("id").cloned() else {
                    return self.answer(Json::Null, Err(bad_request("a request needs an id")));
                };
                let answer = match op.as_str() {
                    "hello" => Ok(vec![
                        ("protocol", PROTOCOL.into()),
                        ("engine", "tinyasr".into()),
                        ("version", env!("CARGO_PKG_VERSION").into()),
                    ]),
                    "load" => self.load(&fields),
                    "unload" => self.unload(&fields),
                    "detect" => self.detect(&fields, &sound),
                    "transcribe" => self.transcribe(&fields, &sound),
                    "live.start" => self.start(&fields),
                    "live.finish" => self.finish(&fields)?,
                    _ => Err(Failure("unknown_op", "this helper does not know the op".into())),
                };
                self.answer(id, answer)
            }
        }
    }

    fn write(&mut self, json: &Json) -> io::Result<()> {
        self.output.write_all(format!("{json}\n").as_bytes())?;
        self.output.flush()
    }

    fn answer(&mut self, id: Json, answer: Answer) -> io::Result<()> {
        let (ok, rest) = match answer {
            Ok(fields) => (true, fields),
            Err(Failure(code, message)) => (false, vec![("error", code.into()), ("message", message.into())]),
        };
        let fields = [("id", id), ("ok", ok.into())].into_iter().chain(rest);
        self.write(&Json::Object(fields.map(|(name, value)| (name.into(), value)).collect()))
    }

    fn load(&mut self, fields: &Json) -> Answer {
        let name = text_field(fields, "model")?;
        let files = fields.get("files").ok_or_else(|| bad_request("files is missing"))?;
        let threads = fields.get("threads").and_then(Json::whole_number).unwrap_or(1).clamp(1, MAX_THREADS) as usize;
        if self.models.get(name).is_none_or(|loaded| loaded.files != *files) {
            // The old one goes first, so that there is never memory for both.
            self.models.remove(name);
            let model = load_model(files, threads)?;
            self.models.insert(name.into(), Loaded { files: files.clone(), model });
        }
        let languages: Vec<Json> = match &self.models[name].model {
            Model::LanguagePack(models) => models.langs().into_iter().map(Json::from).collect(),
            Model::LanguageDetection(model) => {
                model.languages().iter().filter(|l| *l != "other").map(|l| l.as_str().into()).collect()
            }
        };
        Ok(vec![("languages", Json::List(languages))])
    }

    /// A live session keeps its model until it ends.
    fn unload(&mut self, fields: &Json) -> Answer {
        let name = text_field(fields, "model")?;
        self.models.remove(name).map(|_| vec![]).ok_or_else(unknown_model)
    }

    fn language_pack(&self, fields: &Json) -> Result<&Arc<Models>, Failure> {
        match self.models.get(text_field(fields, "model")?).map(|loaded| &loaded.model) {
            Some(Model::LanguagePack(models)) => Ok(models),
            Some(_) => Err(bad_request("the model only detects languages")),
            None => Err(unknown_model()),
        }
    }

    fn detect(&self, fields: &Json, sound: &[u8]) -> Answer {
        let model = match self.models.get(text_field(fields, "model")?).map(|loaded| &loaded.model) {
            Some(Model::LanguageDetection(model)) => model,
            Some(_) => return Err(bad_request("the model does not detect languages")),
            None => return Err(unknown_model()),
        };
        // The model hears no difference between the kinds of one language, such as zh-Hans and zh-Hant.
        let base = |code: &str| code.split(['-', '_']).next().unwrap_or_default().to_ascii_lowercase();
        let mut candidates: Vec<String> = Vec::new();
        for code in text_list(fields, "candidates")? {
            let code = base(code);
            if model.languages().iter().any(|l| base(l) == code) && !candidates.contains(&code) {
                candidates.push(code);
            }
        }
        if candidates.is_empty() {
            return Err(Failure("unknown_language", "the model knows none of the candidates".into()));
        }
        let candidates: Vec<&str> = candidates.iter().map(String::as_str).collect();
        let found = model.detect(&whole_samples(sound)?, &candidates);
        let probability = found.as_ref().map(|(_, p)| Json::Number(format!("{:.4}", p.clamp(0.0, 1.0))));
        let language = found.map(|(language, _)| base(&language));
        Ok(vec![("language", language.into()), ("probability", probability.unwrap_or(Json::Null))])
    }

    fn transcribe(&self, fields: &Json, sound: &[u8]) -> Answer {
        let models = self.language_pack(fields)?;
        let (language, hot_words) = (text_field(fields, "language")?, text_list(fields, "hotWords")?);
        let sound = whole_samples(sound)?;
        let mut transcription = Transcription::new(models, language, DEFAULT_BEAM).map_err(unknown_language)?;
        transcription.set_context_phrases(&usable_hot_words(&hot_words), HOT_WORD_SCORE);
        transcription.push(&sound);
        transcription.finish();
        let mut text = String::new();
        for words in transcription {
            append(&mut text, &words);
        }
        let ends_sentence = if models.has_end_of_turn() { ends_sentence(&text) } else { None };
        Ok(vec![("text", text.into()), ("endsSentence", ends_sentence.into())])
    }

    fn start(&mut self, fields: &Json) -> Answer {
        let session = session_field(fields)?;
        let models = Arc::clone(self.language_pack(fields)?);
        let (language, hot_words) = (text_field(fields, "language")?, text_list(fields, "hotWords")?);
        if self.live.contains_key(&session) {
            return Err(bad_request("the session exists already"));
        }
        let live = Live::new(models, language, &usable_hot_words(&hot_words)).map_err(unknown_language)?;
        self.live.insert(session, live);
        Ok(vec![])
    }

    fn audio(&mut self, session: u64, sound: &[u8]) -> io::Result<()> {
        if !self.live.contains_key(&session) {
            return Ok(());
        }
        let Some(sound) = samples(sound) else {
            self.live.remove(&session);
            return self.write(&object([
                ("event", "live.error".into()),
                ("session", session.into()),
                ("error", "the sound ends inside a sample".into()),
            ]));
        };
        for step in sound.chunks(LIVE_STEP) {
            if self.queue.is_cancelled(session) {
                break;
            }
            self.recognize(session, |live| live.push(step))?;
        }
        Ok(())
    }

    fn finish(&mut self, fields: &Json) -> io::Result<Answer> {
        let session = match session_field(fields) {
            Ok(session) => session,
            Err(failure) => return Ok(Err(failure)),
        };
        if !self.queue.is_cancelled(session) {
            self.recognize(session, Session::finish)?;
        }
        let known = self.live.remove(&session).is_some() && !self.queue.is_cancelled(session);
        Ok(if known { Ok(vec![]) } else { Err(Failure("unknown_session", "there is no such session".into())) })
    }

    /// Does one step of a live session and sends the text if it is different then.
    fn recognize(&mut self, session: u64, step: impl FnOnce(&mut Session<'static>) -> Vec<Event>) -> io::Result<()> {
        let Some(live) = self.live.get_mut(&session) else { return Ok(()) };
        let events = step(&mut live.session);
        if !live.update(events) || self.queue.is_cancelled(session) {
            return Ok(());
        }
        let event = object([
            ("event", "live".into()),
            ("session", session.into()),
            ("settled", live.settled.as_str().into()),
            ("open", live.open.as_str().into()),
        ]);
        self.write(&event)
    }
}

fn unknown_model() -> Failure {
    Failure("unknown_model", "load the model first".into())
}

fn unknown_language(_: String) -> Failure {
    Failure("unknown_language", "the model does not have the language".into())
}

fn load_failed(error: &str) -> Failure {
    Failure("load_failed", error.into())
}

fn load_model(files: &Json, threads: usize) -> Result<Model, Failure> {
    let path = |role: &str| files.get(role).and_then(Json::text);
    let vad = path("vad").ok_or_else(|| bad_request("files needs vad"))?;
    match (path("asr"), path("lid")) {
        (Some(asr), None) => {
            let mut models = Models::load_file(asr, vad).map_err(load_failed)?;
            models.set_threads(threads);
            Ok(Model::LanguagePack(Arc::new(models)))
        }
        (None, Some(lid)) => {
            let vad = std::fs::read(vad).map_err(|_| load_failed("vad file: cannot read"))?;
            let mut model = lid::Model::from_file(lid).map_err(load_failed)?;
            model.set_vad(&vad).map_err(load_failed)?;
            model.set_threads(threads);
            Ok(Model::LanguageDetection(Box::new(model)))
        }
        _ => Err(bad_request("files needs either asr or lid")),
    }
}

fn text_field<'a>(fields: &'a Json, name: &str) -> Result<&'a str, Failure> {
    fields.get(name).and_then(Json::text).ok_or_else(|| bad_request(&format!("{name} is missing or not a text")))
}

fn session_field(fields: &Json) -> Result<u64, Failure> {
    fields.get("session").and_then(Json::whole_number).ok_or_else(|| bad_request("session is missing or not a number"))
}

/// A list of texts. It can be left out.
fn text_list<'a>(fields: &'a Json, name: &str) -> Result<Vec<&'a str>, Failure> {
    match fields.get(name) {
        None | Some(Json::Null) => Some(vec![]),
        Some(Json::List(items)) => items.iter().map(Json::text).collect::<Option<_>>(),
        Some(_) => None,
    }
    .ok_or_else(|| bad_request(&format!("{name} is not a list of texts")))
}

fn whole_samples(sound: &[u8]) -> Result<Vec<f32>, Failure> {
    samples(sound).ok_or_else(|| bad_request("the sound ends inside a sample"))
}
