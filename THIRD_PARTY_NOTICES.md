# Third-party notices

## Open Voice Bridge

- Project: `nijez/open-voice-bridge`
- Source: <https://github.com/nijez/open-voice-bridge>
- License: GNU General Public License v3.0 only (`GPL-3.0-only`)
- Copyright (C) 2026 Open Voice Bridge contributors
- Its first version was named XiaomiRemoteBridgeMac: Copyright (C) 2026 XiaomiRemoteBridgeMac contributors

SayAll, which ClickMic is based on, was originally forked from this project. Parts of its code remain in ClickMic, mainly for the Bluetooth connection, the remote's voice and buttons, and audio output.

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
