# How voice typing works

ClickMic turns speech into text on the Mac. The recognizer is a speech engine behind one interface, `SpeechEngine`, so that another one can take its place. There are five engines: TinyASR, the one that is part of macOS 26 and later, and on Macs with Apple silicon Qwen3-ASR, Cohere Transcribe 2 nano and Cohere Transcribe 2.

## From the button to the text field

```
remote or Mac microphone
        │  sound, 16 000 samples a second
        ▼
BridgeAppModel            a press of the voice button starts and ends a voice session
        │
        ▼
SoundLeveler              makes the voice equally loud, near or far
        ▼
BuiltInVoiceTyping        picks the engine and the languages, delivers the text
        ▼
VoiceTypingSession  ───►  preview on the screen
        │                 cuts the sound at pauses, applies the person's words
        ▼
SpeechEngine              a speech helper, a program of its own; for Apple Speech: macOS
        │  text
        ▼
the text field in front or the clipboard, and History if the person turned it on
```

`SoundLeveler` takes out rumble below 80 Hz, moves the voice slowly to about -25 dB and keeps loud moments below -1 dB. It adds no delay. `MicrophoneLeveler` in the app remembers the gain of each microphone until ClickMic quits. The virtual microphone and the recordings in History get the same sound. With "Automatic level" switched off, the sound stays as it is.

Two things are on purpose:

- **Pauses are found in the original sound,** which is why `append` takes both. The gain also moves the background, and `SpeechDetector` compares every moment with the background before it.
- **Noise is not removed.** Speech engines are made for sound with noise in it, and understand less of what a noise filter leaves.

macOS does not tell every time whether a text field is selected. So `TextInserter` offers the text on the clipboard, presses Command-V and looks whether an app takes it. If none does within 0.7 seconds, the text stays on the clipboard, and the preview says "Saved in clipboard".

If History is on, `BridgeAppModel` keeps the text and the sound of every press, whichever app is in front. For a password field, and if nothing was heard, neither of them stays.

`BridgeAppModel` and `BuiltInVoiceTyping` are in `Sources/RemoteMic`. The rest is in `Packages/VoiceTyping` and knows nothing about the app.

| Part | Files in `Packages/VoiceTyping/Sources` |
| --- | --- |
| The interface and its types | `VoiceTyping/Core` |
| The same loudness for every microphone | `VoiceTyping/Sound` |
| One press of the button, own words | `VoiceTyping/Session` |
| The engines | `VoiceTyping/Engines` |
| Starting a speech helper and talking to it | `VoiceTyping/Helper` |
| Downloading and keeping languages | `VoiceTyping/Models` |
| The preview | `VoiceTypingUI` |

## The two modes

- **Live:** the engine hears the sound while the person speaks. It reports words that no longer change (`settled`) and newer words that still can (`open`).
- **Recording:** the session cuts the sound at pauses of 0.3 to 0.5 seconds, and the engine gets each part as a whole. This is usually more accurate.

An engine that only knows finished sound can still be live if it is fast. With `repeatsForLive`, the session cuts the sound at pauses as in recording mode, and between the pauses it lets the engine recognize the unfinished sentence every 0.4 seconds or less often. The engine never works more than half of the time for this, so new words come later on a slow Mac. If one look would take longer than 1.2 seconds, a sentence appears only when it is finished. The text at the end is the same as in recording mode.

An engine names the modes it can do in `features.modes`. With several languages, the session first asks `detectLanguage`, if the engine can do that. An engine with `recognizesEveryLanguage` needs no such question: it writes down whatever is spoken and says afterwards which language it was.

## What an engine has to do

- **Say what it can do:** `features` has the languages, the modes, and whether it uses hot words and notices the language.
- **Say if it can run:** `isAvailable` is false if this Mac or this build does not have what it needs. The app then leaves it out.
- **Load early, free on request:** `prepare` loads the languages ahead of time. After `unload`, the next call loads them again.
- **Answer, or fail with a `SpeechEngineError`:** the app turns these errors into texts. It never shows the message in `failed`, which is only for the log.
- **Work with calls from any thread.** Sound for a live recognition arrives in order, and `append` must not wait.
- **Keep quiet:** no recognized text, hot words or sound in the log, in an error or in a file.
- **Stay offline:** only the `installer` may download something, and only after a person has added a language.

Everything else works with any engine: cutting at pauses, corrections, the preview, the settings and the text field.

## Languages

ClickMic comes without languages. A person adds them on the Voice Typing page. `TinyASRCatalog` lists the files of each language with their address, size and SHA-256. `ModelStore` downloads them, checks them, and keeps a file only if it is the expected one. Several languages can share a file. Then they come and go together. Qwen3-ASR and the two models of Cohere Transcribe each have one download for all languages, so the page shows it as one row.

## A recognizer as a program of its own

TinyASR runs in `clickmic-tinyasr`, Qwen3-ASR in `clickmic-qwen3-asr` and Cohere Transcribe in `clickmic-cohere-transcribe`, small programs inside the app. If one crashes, ClickMic goes on and starts it again. [The protocol](speech-helper-protocol.md) is the same for all of them, and other recognizers can use it too. An engine that uses a macOS framework does not need a helper.

[CONTRIBUTING.md](../CONTRIBUTING.md#add-a-speech-engine) has the steps to add an engine.
