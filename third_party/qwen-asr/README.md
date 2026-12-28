# qwen-asr

Runs the speech recognition model Qwen3-ASR in plain C. ClickMic's helper program `helpers/qwen3-asr` uses it.

- Source: <https://github.com/antirez/qwen-asr>, commit `924694251d9e0f18e5d86bbd06aa3ab5f870002d` (2026-09-30)
- Author: Salvatore Sanfilippo. License: MIT, see `LICENSE`.
- Left out: the command line program, the code for graphics cards of AMD and NVIDIA, the samples and the download script.

## Changes

1. `qwen_transcribe_audio` keeps the tokenizer in memory. It was read from its file for every recording.
2. The length of a text is limited by the length of the sound, 15 tokens a second and 32 more, so that a loop ends soon.
