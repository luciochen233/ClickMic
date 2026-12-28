//! What ClickMic has sent and the recognizer has not handled yet.

use std::collections::VecDeque;
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};

use crate::frame::Frame;
use crate::json::Json;

#[derive(Debug, PartialEq)]
pub enum Message {
    /// Gets exactly one answer.
    Request { op: String, fields: Json, sound: Vec<u8> },
    /// Not a request that can be read, with the reason.
    Unreadable(&'static str),
    Audio { session: u64, sound: Vec<u8> },
    Cancel { session: u64 },
}

impl Message {
    /// None for sound without a session, which nobody waits for.
    pub fn new(frame: Frame) -> Option<Message> {
        let fields = match Json::parse(&frame.json) {
            Ok(fields) => fields,
            Err(reason) => return Some(Message::Unreadable(reason)),
        };
        let session = fields.get("session").and_then(Json::whole_number);
        match fields.get("op").and_then(Json::text) {
            Some("live.audio") => session.map(|session| Message::Audio { session, sound: frame.sound }),
            Some("live.cancel") => session.map(|session| Message::Cancel { session }),
            op => Some(Message::Request { op: op.unwrap_or_default().into(), fields, sound: frame.sound }),
        }
    }
}

#[derive(Default)]
pub struct Queue {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
struct State {
    waiting: VecDeque<Message>,
    /// Sessions with a `Cancel` that is still waiting.
    cancelled: Vec<u64>,
}

impl Queue {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn push(&self, message: Message) {
        let mut state = self.state();
        if let Message::Cancel { session: cancelled } = message {
            // The sound would only be recognized for nobody. Requests stay, because each one gets an answer.
            state.waiting.retain(|m| !matches!(m, Message::Audio { session, .. } if *session == cancelled));
            state.cancelled.push(cancelled);
        }
        state.waiting.push_back(message);
        self.changed.notify_one();
    }

    /// Waits for the next message. Sound for one session that has piled up comes in one piece.
    pub fn next(&self) -> Message {
        let mut state = self.state();
        loop {
            match state.waiting.pop_front() {
                Some(Message::Audio { session, mut sound }) => {
                    while matches!(state.waiting.front(), Some(Message::Audio { session: s, .. }) if *s == session) {
                        if let Some(Message::Audio { sound: more, .. }) = state.waiting.pop_front() {
                            sound.extend(more);
                        }
                    }
                    return Message::Audio { session, sound };
                }
                Some(Message::Cancel { session }) => {
                    if let Some(i) = state.cancelled.iter().position(|s| *s == session) {
                        state.cancelled.remove(i);
                    }
                    return Message::Cancel { session };
                }
                Some(message) => return message,
                None => state = self.changed.wait(state).unwrap_or_else(PoisonError::into_inner),
            }
        }
    }

    /// True as soon as ClickMic has cancelled the session, before the `Cancel` has its turn.
    pub fn is_cancelled(&self, session: u64) -> bool {
        self.state().cancelled.contains(&session)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message(json: &str, sound: &[u8]) -> Option<Message> {
        Message::new(Frame { json: json.into(), sound: sound.into() })
    }

    fn audio(session: u64, sound: &[u8]) -> Message {
        Message::Audio { session, sound: sound.into() }
    }

    #[test]
    fn frames_become_messages() {
        assert_eq!(message(r#"{"op":"live.audio","session":3}"#, &[1, 2]), Some(audio(3, &[1, 2])));
        assert_eq!(message(r#"{"op":"live.cancel","session":3}"#, &[]), Some(Message::Cancel { session: 3 }));
        assert_eq!(message(r#"{"op":"live.audio"}"#, &[1, 2]), None);
        assert_eq!(message(r#"{"op":"live.cancel","session":"3"}"#, &[]), None);
        assert!(matches!(message(r#"{"op":"hello","id":1}"#, &[]), Some(Message::Request { op, .. }) if op == "hello"));
        assert!(matches!(message("[]", &[]), Some(Message::Request { op, .. }) if op.is_empty()));
        assert!(matches!(message("{", &[]), Some(Message::Unreadable(_))));
    }

    #[test]
    fn waiting_sound_of_one_session_is_joined() {
        let queue = Queue::default();
        for (session, sound) in [(1, [1, 2]), (1, [3, 4]), (2, [5, 6]), (1, [7, 8])] {
            queue.push(audio(session, &sound));
        }
        assert_eq!(queue.next(), audio(1, &[1, 2, 3, 4]));
        assert_eq!(queue.next(), audio(2, &[5, 6]));
        assert_eq!(queue.next(), audio(1, &[7, 8]));
    }

    #[test]
    fn cancelling_drops_the_waiting_sound_at_once() {
        let queue = Queue::default();
        let finish = message(r#"{"op":"live.finish","id":9,"session":1}"#, &[]).unwrap();
        queue.push(audio(1, &[1, 2]));
        queue.push(audio(2, &[5, 6]));
        queue.push(finish);
        queue.push(Message::Cancel { session: 1 });
        assert!(queue.is_cancelled(1) && !queue.is_cancelled(2));
        assert_eq!(queue.next(), audio(2, &[5, 6]));
        assert!(matches!(queue.next(), Message::Request { op, .. } if op == "live.finish"));
        assert!(queue.is_cancelled(1));
        assert_eq!(queue.next(), Message::Cancel { session: 1 });
        assert!(!queue.is_cancelled(1));
    }

    #[test]
    fn next_waits_for_a_message() {
        let queue = Queue::default();
        std::thread::scope(|scope| {
            let next = scope.spawn(|| queue.next());
            queue.push(Message::Cancel { session: 4 });
            assert_eq!(next.join().unwrap(), Message::Cancel { session: 4 });
        });
    }
}
