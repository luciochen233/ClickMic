# TinyASR

Speech recognition for ClickMic's voice typing. `helpers/tinyasr` builds it into a small program.

- Project: `dkaraush/tinyasr`
- Source: <https://github.com/dkaraush/tinyasr>
- Commit: `39021c5372df3d311c9968583c60331e03ab097b`
- License: GNU General Public License v3.0 or later (`GPL-3.0-or-later`), see [LICENSE](LICENSE)

Only `src`, `Cargo.toml` and `LICENSE` are here, unchanged except for the list below. The speech models are not in this repository. ClickMic downloads them when a person asks for a language.

## Changes

TinyASR's code has been modified for ClickMic since 2026-12-28. Each change is a commit of its own in ClickMic's history.

1. **Chinese and Japanese keep the rest of a phrase that crosses a cut.** By sennett-lau, [pull request 47](https://github.com/dkaraush/tinyasr/pull/47), unchanged.
2. **Live mode writes nothing for the silence after a sentence.** By SVolsa, [pull request 34](https://github.com/dkaraush/tinyasr/pull/34), without its test, which needs a model that ClickMic does not use.
3. **Live mode keeps very short words that it hears late.** By MykhailoMS, [pull request 33](https://github.com/dkaraush/tinyasr/pull/33), unchanged. It only makes a difference in the languages with an end-of-turn detector: English, Spanish, Italian and Portuguese.
4. **Live mode keeps the first word after a sentence.** Reported by AlphaMiro9 with an idea for the fix, [issue 30](https://github.com/dkaraush/tinyasr/issues/30). The version here also looks at where the last finished word ends, so that it cannot come twice.
5. **Live mode keeps short words that only the first pass heard, also at the end of the recording.** By ClickMic. Before, this only worked when a pause ended the sentence.
6. **Japanese sentences no longer end in `。.`** By ClickMic. The Japanese model file does not say which marks end a sentence, so a full stop was added after a pause.
7. **Chinese and Japanese text is cut at its punctuation.** By ClickMic. The model writes several sentences as one word there. Such a word could not be cut, so live text was never final before a long pause, and recordings over 20 seconds lost words at the cut.
8. **Hot words are expected the way they are written, also inside Chinese and Japanese text.** By ClickMic. Before, other capital letters were just as welcome ("Swiftui"), a Chinese word only counted after a space or a mark, and only the first 64 words were used. Now it is 1000.
9. **Japanese speech goes on after a pause.** By ClickMic. After 0.6 seconds of silence or more, the model often wrote nothing for the next sentence. It now hears at most 0.64 seconds of a pause, other languages still 1.6 seconds.
10. **`Models::has_end_of_turn`** says whether a language pack can hear that a sentence is over. By ClickMic.
