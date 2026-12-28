# Speech helper protocol, version 1

A speech helper is a small program inside ClickMic that runs one speech recognizer. ClickMic starts it, sends it sound and gets text back. If it crashes, ClickMic goes on and starts it again. Any recognizer can be added this way; `helpers/tinyasr` is the first.

## Transport

ClickMic writes to the helper's standard input and reads from its standard output. Standard error is for short technical messages. Neither side ever writes recognized text or hot words to standard error or to a file. The helper ends when its standard input closes. It opens no network connection.

**To the helper:** frames, one after the other.

| Bytes | Content |
| --- | --- |
| 4 | length of the JSON, unsigned, little endian |
| 4 | length of the sound, unsigned, little endian, 0 if there is none |
| … | the JSON object, UTF-8 |
| … | the sound: 16-bit signed little endian samples, mono, 16 000 a second |

A JSON length over 1 MiB or a sound length over 64 MiB is an error: the helper prints a message to standard error and exits with status 2.

**From the helper:** one JSON object per line, UTF-8, `\n` at the end.

## Requests

Every request has `"op"`. Requests with an `"id"` (a number chosen by ClickMic, unique per process) get exactly one line with the same `"id"`: either a result or an error. Requests are handled in the order they arrive.

| op | Fields | Answer |
| --- | --- | --- |
| `hello` | `id` | `{"id":1,"ok":true,"protocol":1,"engine":"tinyasr","version":"…"}` |
| `load` | `id`, `model` (a name for later use), `files` (object: role → path), `threads` | `{"id":2,"ok":true,"languages":["zh-Hans","zh-Hant"]}`. Loading a model name again with the same files answers at once. |
| `unload` | `id`, `model` | `{"id":3,"ok":true}` |
| `detect` | `id`, `model`, `candidates` (language codes), sound | `{"id":4,"ok":true,"language":"zh","probability":0.97}`, or `"language":null` if nobody speaks |
| `transcribe` | `id`, `model`, `language`, `hotWords`, sound | `{"id":5,"ok":true,"text":"…","endsSentence":true}`. `endsSentence` may be null. |
| `live.start` | `id`, `session` (a number chosen by ClickMic), `model`, `language`, `hotWords` | `{"id":6,"ok":true}` |
| `live.audio` | `session`, sound | none; texts follow as events |
| `live.finish` | `id`, `session` | the last event for the session, then `{"id":7,"ok":true}` |
| `live.cancel` | `session` | none, and no more events for the session |

Unknown fields are ignored. Sound for a session that does not exist is ignored.

## Events

```json
{"event":"live","session":3,"settled":"Text that no longer changes.","open":"text that can"}
```

`settled` and `open` hold everything since the start of the session, with correct spacing and punctuation. An event is sent only when one of them changed. If a session fails: `{"event":"live.error","session":3,"error":"…"}`, and the session is over.

## Errors

`{"id":5,"ok":false,"error":"unknown_model","message":"for the log"}`. The codes are `bad_request`, `unknown_op`, `unknown_model`, `unknown_language`, `load_failed`, `unknown_session` and `failed`. A message never holds recognized text or hot words.

## Models of the TinyASR helper

| Model | `files` |
| --- | --- |
| a language pack | `asr` (`.tzf`), `vad` (`silero_vad.onnx`) |
| language detection | `lid` (`tinylid.bin`), `vad` (`silero_vad.onnx`) |

`detect` needs the language detection model, `transcribe` and `live.*` need a language pack. Language codes are the model's own: `en`, `de`, `es`, `fr`, `pt`, `ja`, `ko`, `zh-Hans`, `zh-Hant`; `detect` answers `zh` for both kinds of Chinese.

## Model of the Qwen3-ASR helper

| Model | `files` |
| --- | --- |
| Qwen3-ASR 0.6B | `config` (`config.json`), `vocab` (`vocab.json`), `merges` (`merges.txt`), `weights` (`model.safetensors`) |

The files need exactly these names and have to be in one folder. Otherwise `load` answers `bad_request`. There is no `detect` and no `live.*`; both answer `unknown_op`.

The model hears by itself which language is spoken, also when it changes in the middle of a sentence. `language` in `transcribe` does not change that. It only decides how Chinese is written: with `zh-Hant`, the text gets Traditional characters, unless it has Japanese kana in it.
