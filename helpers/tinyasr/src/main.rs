//! ClickMic's speech helper for TinyASR: sound in, text out. See docs/speech-helper-protocol.md.
//!
//! One thread reads what ClickMic sends into a queue, the main thread recognizes.

#![deny(unsafe_code)]

mod frame;
mod json;
mod queue;
mod text;
mod worker;

use std::io;
use std::process::exit;

use frame::read_frame;
use queue::{Message, Queue};
use worker::Worker;

const BAD_INPUT: i32 = 2;
const INTERNAL_ERROR: i32 = 3;

fn main() {
    stop_on_panic();
    let queue = Queue::default();
    std::thread::scope(|scope| {
        scope.spawn(|| read(&queue));
        let mut worker = Worker::new(&queue, io::stdout().lock());
        while worker.handle(queue.next()).is_ok() {}
        // Nobody reads the answers any more.
        exit(0);
    });
}

/// Ends the helper when the input ends. ClickMic is gone then, and nobody needs the waiting work.
fn read(queue: &Queue) {
    let mut input = io::stdin().lock();
    loop {
        match read_frame(&mut input) {
            Ok(Some(frame)) => {
                if let Some(message) = Message::new(frame) {
                    queue.push(message);
                }
            }
            Ok(None) => exit(0),
            Err(reason) => {
                eprintln!("clickmic-tinyasr: {reason}");
                exit(BAD_INPUT);
            }
        }
    }
}

/// Without this, a panic would leave ClickMic waiting, and its message can quote the recognized text.
fn stop_on_panic() {
    std::panic::set_hook(Box::new(|info| {
        let place = info.location().map(|l| format!(" at {}:{}", l.file(), l.line())).unwrap_or_default();
        eprintln!("clickmic-tinyasr: internal error{place}");
        exit(INTERNAL_ERROR);
    }));
}

#[cfg(test)]
mod tests {
    /// Runs itself again, because the panic ends the whole process.
    #[test]
    fn a_panic_ends_the_process_without_its_message() {
        const CHILD: &str = "CLICKMIC_TINYASR_PANIC";
        if std::env::var_os(CHILD).is_some() {
            super::stop_on_panic();
            std::thread::spawn(|| panic!("something that was said")).join().ok();
            unreachable!("the process is over");
        }
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["a_panic_ends_the_process_without_its_message", "--nocapture"])
            .env(CHILD, "1")
            .output()
            .unwrap();
        let message = String::from_utf8_lossy(&output.stderr);
        assert_eq!(output.status.code(), Some(super::INTERNAL_ERROR), "{message}");
        assert!(message.contains("internal error at src/main.rs:"), "{message}");
        assert!(!message.contains("said"), "{message}");
    }
}
