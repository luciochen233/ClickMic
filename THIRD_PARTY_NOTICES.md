# Third-party notices

## Open Voice Bridge

- Project: `nijez/open-voice-bridge`
- Source: <https://github.com/nijez/open-voice-bridge>
- License: GNU General Public License v3.0 only (`GPL-3.0-only`)
- Copyright (C) 2026 Open Voice Bridge contributors
- Its first version was named XiaomiRemoteBridgeMac: Copyright (C) 2026 XiaomiRemoteBridgeMac contributors

SayAll, which ClickMic is based on, was originally forked from this project. Parts of its code remain in ClickMic, mainly for the Bluetooth connection, the remote's voice and buttons, and audio output.

## TinyASR

- Project: `dkaraush/tinyasr`
- Source: <https://github.com/dkaraush/tinyasr>
- Pinned source revision: `39021c5372df3d311c9968583c60331e03ab097b`
- License: GNU General Public License v3.0 or later (`GPL-3.0-or-later`)

ClickMic's voice typing uses TinyASR to turn speech into text. The app contains it as a program of its own, `Contents/Helpers/clickmic-tinyasr`. That program is built from `helpers/tinyasr` and from TinyASR's source code in `third_party/tinyasr`, which the ClickMic contributors have changed since 2026-12-28. `third_party/tinyasr/README.md` lists the changes. The license text is in `LICENSE.md`, in the source code and inside the app.

## qwen-asr

- Project: `antirez/qwen-asr`
- Source: <https://github.com/antirez/qwen-asr>
- Pinned source revision: `924694251d9e0f18e5d86bbd06aa3ab5f870002d`
- License: MIT

The app for Macs with Apple silicon contains `Contents/Helpers/clickmic-qwen3-asr`. That program runs the speech model Qwen3-ASR. It is built from `helpers/qwen3-asr` and from the source code of qwen-asr in `third_party/qwen-asr`. `third_party/qwen-asr/README.md` lists what the ClickMic contributors changed.

```
MIT License

Copyright (c) 2026 Salvatore Sanfilippo

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## cohere-asr

- Project: `antirez/cohere-asr.c`
- Source: <https://github.com/antirez/cohere-asr.c>
- Pinned source revision: `41d2e04e75ed663a369b477e06eda7d29012f14f`
- License: MIT, Copyright (c) 2026 Salvatore Sanfilippo

The app for Macs with Apple silicon contains `Contents/Helpers/clickmic-cohere-transcribe`. That program runs the speech models Cohere Transcribe 2 and Cohere Transcribe 2 nano. It is built from `helpers/cohere-transcribe` and from parts of the source code of cohere-asr in `third_party/cohere-asr`. `third_party/cohere-asr/README.md` lists what the ClickMic contributors changed. The license text is the one above, under qwen-asr, with the same copyright line.

## Speech models

ClickMic comes without speech models. When you add a language for voice typing, ClickMic downloads its files from TinyASR's repository on GitHub, or from [TinyASR's page on Hugging Face](https://huggingface.co/TelegramMessenger/TinyASR). It checks that they are the expected files.

| Files | What they do | License |
| --- | --- | --- |
| `en-es-it-pt.tzf`, `fr-de.tzf`, `ja.tzf`, `ko.tzf`, `zh.tzf` | turn speech into text | `GPL-3.0-or-later` |
| `tinylid.bin` | notices which language is spoken | `GPL-3.0-or-later` |
| `silero_vad.onnx` | notices when someone speaks | MIT, see [Silero VAD](#silero-vad) |

TinyASR's README says about its models:

> tinyasr, including the model files in `models/`, is licensed under the GNU General Public License v3.0 or later.

> Models were trained primarily on YODAS v3 (ESPnet, CC BY 3.0), a corpus of Creative Commons-licensed YouTube audio; see the dataset card for per-source attribution.

[YODAS v3](https://huggingface.co/datasets/espnet/yodas3) is a collection of recordings that were published under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). The collection itself is published under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It is described in: William Chen, Shinnosuke Takamichi, Sayaka Shiota, Satoru Fukayama, Samuele Cornell and Shinji Watanabe, “YODAS v3: Over 1 Million Hours of High-Bandwidth, Stereophonic, Multilingual Speech”, Interspeech 2026, <https://doi.org/10.21437/Interspeech.2026-386>. ClickMic contains none of these recordings.

TinyASR describes `tinylid.bin` as a “4-bit Whisper-tiny encoder”. [Whisper](https://github.com/openai/whisper) is by OpenAI and has the MIT license, Copyright (c) 2022 OpenAI.

When you add Qwen3-ASR, ClickMic downloads `Qwen/Qwen3-ASR-0.6B` from [its page on Hugging Face](https://huggingface.co/Qwen/Qwen3-ASR-0.6B). The model is by the Qwen team of Alibaba Cloud and has the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). ClickMic does not change it.

When you add Cohere Transcribe 2 or Cohere Transcribe 2 nano, ClickMic downloads these files from Hugging Face. All of them have the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0), as their pages say. ClickMic does not change them.

| Files | What they are | By |
| --- | --- | --- |
| `cohere-transcribe-2-nano-q8_0.gguf` from [cstr/cohere-transcribe-2.0-nano-GGUF](https://huggingface.co/cstr/cohere-transcribe-2.0-nano-GGUF) | the small model, with 8 bits for each number | Cohere, made smaller by cstr |
| `cohere-transcribe-2-q5_k.gguf` from [cstr/cohere-transcribe-2.0-GGUF](https://huggingface.co/cstr/cohere-transcribe-2.0-GGUF) | the large model, with 5 bits for each number | Cohere, made smaller by cstr |
| `tokenizer.json` from [CohereLabs/cohere-transcribe-2.0-nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) | the pieces of words that both models write | Cohere |
| `weights.pt` from [diarize-io/cohere-transcribe-2.0-context-lora](https://huggingface.co/diarize-io/cohere-transcribe-2.0-context-lora) | an add-on that lets the large model read a list of words | Diarize |

## Silero VAD

- Project: `snakers4/silero-vad`
- Source: <https://github.com/snakers4/silero-vad>
- License: MIT

ClickMic downloads this model together with the first language, from TinyASR's repository.

```
MIT License

Copyright (c) 2020-present Silero Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Rust standard library

- Project: `rust-lang/rust`
- Source: <https://github.com/rust-lang/rust>
- License: MIT or Apache License 2.0. ClickMic uses it under the MIT license.
- Copyright (c) The Rust Project Contributors

`clickmic-tinyasr` is written in Rust, so it contains Rust's standard library and small libraries that belong to it, among them `gimli`, `addr2line`, `object`, `hashbrown`, `memchr` and `rustc-demangle`. All of them can be used under the MIT license. Its text is the same as the one above. The file `COPYRIGHT-library.html` of every Rust release names their authors.

## Oxanium

- Project: Google Fonts Oxanium
- Source: <https://github.com/google/fonts/tree/main/ofl/oxanium>
- License: SIL Open Font License 1.1 (`OFL-1.1`)
- Copyright 2019 The Oxanium Project Authors (https://github.com/sevmeyer/oxanium)

The sidebar and Settings brand names use the bundled Oxanium SemiBold font (weight 600). The license text is in `Resources/Fonts/OFL.txt` in the source code and in `Fonts/OFL.txt` inside the app.

## remote-bridge-hub

- Project: `xxb26553663-star/remote-bridge-hub`, now `2655ai/remote-bridge-hub`
- Source: <https://github.com/2655ai/remote-bridge-hub>
- Reference revision: `8a93f321ac71a602300c6cd77f7256fa4b63068e`
- License: GNU General Public License v3.0 only (`GPL-3.0-only`)

The Xiaomi RC003 ATVV UUIDs, microphone command behavior, IMA/DVI ADPCM decoding order, capability parsing, and HID usage mapping were adapted from this project. The macOS implementation uses Apple public frameworks and does not include that project's Windows injection, VB-CABLE packaging, commercial branding, or customer systems.

## BlackHole

- Project: `ExistentialAudio/BlackHole`
- Source: <https://github.com/ExistentialAudio/BlackHole>
- Pinned source revision: `v0.7.1` / `e2b22aaaba4e507a097131704bf96dabc004d9cf`
- License: GNU General Public License v3.0 (`GPL-3.0`)
- BlackHole © 2019–2026 Existential Audio Inc.

ClickMic can use an installed BlackHole 2ch as its virtual microphone. BlackHole is not included in ClickMic.

`scripts/build-virtual-mic-driver.sh` can also build a separate driver, `ClickMic.driver`. It is a modified version of BlackHole, changed since 2026-07-22, first by the SayAll contributors and then by the ClickMic contributors. The script downloads the pinned BlackHole source, applies `third_party/blackhole/blackhole-device-usb.patch` and builds it with ClickMic's names. The changes are:

- the device reports USB as its connection type, for apps that ignore virtual devices;
- the driver has its own name, icon, maker name and plug-in ID, so it can be installed next to BlackHole and doesn't change it.

The finished driver contains BlackHole's license and a copy of the patch, `CHANGES.patch`.

The BlackHole name and logo belong to Existential Audio Inc. BlackHole's license does not allow their use for modified versions without written permission. `ClickMic.driver` is not made or endorsed by Existential Audio Inc.

## MiRemoteVoice

- Project: `VincentKingHsu/MiRemoteVoice`
- Source: <https://github.com/VincentKingHsu/MiRemoteVoice>
- Reference release: `v1.0.0-beta.1`
- Application license: MIT

The virtual microphone design is informed by MiRemoteVoice: a separate device made from BlackHole reports USB as its connection type, so that more apps list it. ClickMic does this with a patch to BlackHole's source code and does not use MiRemoteVoice's script, which edits a copy of an installed BlackHole driver.

## Product names and setup pictures

RC001 and RC003 are model numbers of Xiaomi remotes. The 3D remotes in the downloads were made for ClickMic and show no name or logo of Xiaomi.

`Resources/Onboarding` contains cropped pictures of settings screens in macOS, Vokie, Feishu and WeChat, used only to explain setup. They have been edited: most have green frames around the settings to change, and the two `vokie-step-2` pictures show "BlackHole 2ch" as the microphone name.

The pictures were published with SayAll's source code. The GPL gives you no rights in the interfaces, names or logos they show. Those belong to their owners, who are not affiliated with ClickMic.
