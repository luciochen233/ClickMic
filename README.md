<p align="center">
  <img src="Resources/AppIcons/dark.png" width="120" alt="">
</p>

<h1 align="center">ClickMic</h1>

<p align="center">Turns a Xiaomi Bluetooth remote into a wireless microphone and shortcut pad for your Mac.</p>

<p align="center">
  <a href="https://github.com/luciochen233/ClickMic/releases/latest"><b>Download for Mac</b></a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

<p align="center">
  <img src="docs/screenshots/en/buttons.png" width="860" alt="The Buttons page of ClickMic, with the remote in 3D and the action of every button in a table">
</p>

Hold the voice button on the remote and speak. ClickMic types what you say into the text field you are in.

<p align="center">
  <img src="docs/screenshots/en/preview.png" width="700" alt="A small remote that becomes a text box while you speak, in three steps">
</p>

ClickMic is free and open source, and works without an account. Your voice, text and settings stay on your Mac. ClickMic goes online only to download the languages you add.

## What it does

- **Voice typing.** Speak in any app. You see the text at the bottom of the screen while you speak, or after each pause. When you release the button, it goes into the text field. If none is selected, it stays on the clipboard, and you paste it with ⌘V. If you add several languages, ClickMic notices which one you are speaking. [How to start](#start-voice-typing)
- **Your own words.** Add names and special words, and enter what ClickMic should correct.
- **Other voice typing apps.** You can keep using Typeless, Vokie or another app. ClickMic then sends it the remote's voice through a [virtual microphone](#virtual-microphone).
- **Mac microphone.** Speak without the remote, with any microphone of your Mac.
- **Automatic level.** Your voice is equally loud, whether you are near the microphone or far away. You can turn this off.
- **Custom buttons.** Give every button except the voice button an action for a single press, a double press and a long press: keys, shortcuts, opening apps, scrolling, moving the pointer. Click a button on the 3D remote, or pick it from the table with all buttons.
- **Keyboards.** Add a keyboard that uses a cable or Bluetooth, and change any key to any other. A Windows keyboard can get the Globe (Fn) key this way, for example on its Delete key. Changed keys work while ClickMic is open. The app can show a picture of a full-size keyboard or of the Candysign keyboard.
- **Apps.** Go straight to an app's text field or scroll its page from the remote.
- **History.** Optionally keep the text and a recording of everything you say, except in password fields. If another app does the voice typing, ClickMic keeps them only for the apps you add.
- **9 languages, for speaking and for the app.** English, German, Spanish, French, Brazilian Portuguese, Japanese, Korean, Simplified and Traditional Chinese. [Translate the app](Translations/README.md) into yours with the help of AI, without writing code.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/button.png" alt="The OK button is selected on the 3D remote, next to a list of actions"><br>Click a button on the remote and choose what it does on a single, double or long press.</td>
    <td width="50%"><img src="docs/screenshots/en/connection.png" alt="The Connection page with the 3D remote in dark mode"><br>Check the remote and its microphone, here in dark mode.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/voice.png" alt="The Voice Typing page with a field to try it"><br>Add the languages you speak, then try it out.</td>
    <td width="50%"><img src="docs/screenshots/en/statistics.png" alt="The Statistics page with a usage calendar"><br>See how often you used the remote and how long you spoke.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/words.png" alt="The Voice Typing page with the choice of when the text appears, and a list of names and special words"><br>Choose when the text appears, and add names and special words.</td>
    <td width="50%"><img src="docs/screenshots/en/setup.png" alt="The page of the setup guide where you choose your remote, with the remote in 3D"><br>The setup guide helps you to connect the remote and to try everything.</td>
  </tr>
</table>

The screenshots show example data.

## What you need

To use ClickMic:

- A Mac with Apple silicon and macOS 14 or later, or an Intel Mac with macOS 13 or later
- An internet connection to download your languages
- Optional: Xiaomi Bluetooth Remote 2 (RC001) or 2 Pro (RC003). Without one, ClickMic uses your Mac's microphone, and you can add a remote later.

To use another voice typing app, you also need that app and a [virtual microphone](#virtual-microphone).

## Install

1. Download ClickMic from the [latest release](https://github.com/luciochen233/ClickMic/releases/latest). Choose the **apple-silicon** file for a Mac with an Apple chip (M1 or later) and the **intel** file for an Intel Mac. Apple menu > About This Mac shows which one you have.
2. Open the file and drag ClickMic to Applications.
3. Open ClickMic. The first time, macOS blocks it, because it is not signed with a certificate from Apple. Open System Settings > Privacy & Security, scroll down and click **Open Anyway**.

The setup guide then walks you through the permissions, your language and, if you have a remote, pairing and a voice test.

To update, quit ClickMic, download the new version and replace the old one. Your settings stay. macOS blocks the new version once as well and asks for the permissions again. If a permission is already in the list, remove it there first.

### Build it yourself

You need a Mac with Apple silicon, Xcode 27 or later, and [Rust](https://rustup.rs) 1.88 or later. It was tested with Xcode 27.3, which needs macOS 26.6 or later. Open Xcode once so that it can finish its own setup. Then open the Terminal app and run these two commands, one after the other. They get the source, then build and install the app:

```bash
git clone https://github.com/luciochen233/ClickMic.git
```

```bash
cd ClickMic && ./scripts/install-app.sh
```

This puts ClickMic in the Applications folder of your home folder and opens it. An app you build yourself does not show the remote and the keyboards in 3D, because the 3D models are not open source. Keyboards are drawn flat instead. Everything else is the same.

To update later, run `git pull` in the same folder, then `./scripts/install-app.sh` again.

### For another Mac

Build the app without installing it. For an Intel Mac:

```bash
rustup target add x86_64-apple-darwin
```

```bash
RELEASE_VARIANT=intel ./scripts/build-app.sh
```

For another Mac with Apple silicon:

```bash
./scripts/build-app.sh
```

Then copy `dist/ClickMic.app` to the Applications folder of the other Mac and open it there. macOS may block it the first time, as it does with a download.

### Permissions

macOS asks for these permissions. Without a remote, you do not need Bluetooth.

| Permission | Used for |
| --- | --- |
| Bluetooth | connecting to the remote and receiving its sound |
| Input Monitoring | reading the remote's buttons, noticing your voice key when you use a Mac microphone, and, for a keyboard you added, showing the keys you press and changing letters, digits and signs |
| Accessibility | typing what you say into other apps, sending them keys and shortcuts, finding their text fields and scroll areas, and, if another app does the voice typing, reading what you said for History |
| Microphone | only for using a Mac microphone |
| Automation (System Events) | only for the button action that switches between light and dark mode |

Newer versions of macOS use another name for Accessibility: **Device Control and Data Access** in macOS 27.0 to 27.2, and **System & App Protection Override** from macOS 27.3.

### Signing

The scripts sign the app without a certificate ("ad hoc") and with a fixed app ID, so macOS keeps your permissions when you rebuild. The price is that macOS could mistake another program on your Mac for ClickMic if it is signed with the same ID. If you have a signing certificate, you can avoid this by putting `CODE_SIGN_IDENTITY="name of your certificate"` in front of the command.

The downloads have no certificate either, but they do not rely on the app ID, so no other program can pass for them. That is why macOS asks for the permissions again after an update.

## Start voice typing

1. On ClickMic's Voice Typing page, choose **ClickMic** under **Your voice typing app**.
2. Click **Add** next to each language you speak.
3. Click a text field in any app, hold the voice button on the remote and speak. When you release it, the text goes into the text field.

The setup guide does the first two steps with you.

| Languages | Download |
| --- | --- |
| English, Spanish, Brazilian Portuguese | 32 MB |
| French, German | 32 MB |
| Japanese | 39 MB |
| Korean | 38 MB |
| Simplified Chinese, Traditional Chinese | 37 MB |

The languages in one row come together. The first download is 6 MB larger, because it also has the part that all languages share. The files come from [TinyASR](https://github.com/dkaraush/tinyasr), an open-source speech recognizer, on GitHub. If GitHub does not work, ClickMic gets them from Hugging Face. After that, voice typing works without the internet. You can remove a language on the same page.

While you speak, the text is at the bottom of the screen. When you release the button, it goes into the text field. Under **How the Text Appears**, choose what suits you:

- **While you speak:** you see every word at once. The last words can still change.
- **After each pause:** a part appears when you are quiet for a moment, usually with fewer mistakes.

Under **Names and Special Words**, add words that ClickMic should know. If it often writes one of them wrong, enter the wrong spelling too, and ClickMic replaces it.

On a Mac with Apple silicon, you can choose the recognizer under **Turn speech into text with**:

| Recognizer | Good to know |
| --- | --- |
| TinyASR | The languages in the table above. It notices which one you are speaking, and listens for your own words. |
| Apple Speech | Part of macOS 26 and later. macOS downloads the languages from Apple and deletes them when no app needs them. You choose one language at a time. Your own words are corrected in the finished text. |
| Qwen3-ASR | Usually makes fewer mistakes and understands several languages in one sentence. It is one download of 1.88 GB from Hugging Face for all languages, needs more memory and is slower. The text appears after each pause. It listens for about 40 of your own words, the newest ones. |
| Cohere Transcribe 2 nano | One download of 506 MB from Hugging Face for all languages. It is fast, leaves out fillers such as “um”, and prefers your own words when it is not sure. |
| Cohere Transcribe 2 | Like nano, but makes fewer mistakes. One download of 1.55 GB for all languages, and it needs about 1.8 GB of memory. In English, it also reads a list of your own words, the newest 50. |

## Virtual microphone

You only need this so that other apps hear you through ClickMic, for example another voice typing app or a call. ClickMic sends your voice to a virtual microphone, and the app listens to it. Install one of these:

- **[BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole)**, a free audio driver with its own installer. This is the easiest choice.
- **The ClickMic driver**, built from BlackHole's source. It appears as a USB device named ClickMic, which helps with apps that ignore virtual devices.

To build and install the ClickMic driver:

```bash
./scripts/build-virtual-mic-driver.sh
```

```bash
./scripts/install-virtual-mic-driver.sh
```

For an Intel Mac, put `RELEASE_VARIANT=intel` in front of the first command, copy the whole project folder to that Mac, and run the second command there.

The sound on your Mac stops for a moment while the driver is installed.

Then choose it in two places: under **Virtual microphone** on ClickMic's Connection page, and as the microphone in the other app. The app may work online, so check its own privacy policy.

The app always hears something: the remote while you hold its voice button, and otherwise the **backup microphone**, which can be any microphone of your Mac. There is nothing to switch. The backup microphone turns on when an app listens to the virtual microphone, and turns off when it stops. This also works while ClickMic types by itself, so you can choose the virtual microphone for calls and recordings too. On older versions of macOS, you turn on the backup microphone by hand.

To remove the ClickMic driver, run `./scripts/uninstall-virtual-mic-driver.sh`.

## Your data

Everything is stored on your Mac:

- Settings, statistics and your own words: macOS preferences for `com.luciochen.clickmic`. You can export and import your settings as a `.clickmic` file.
- History and the languages you added: `~/Library/Application Support/ClickMic`. History starts once you turn it on. If another app does the voice typing, you also add the apps to save.
- Logs: `~/Library/Logs/ClickMic`, plain text. They contain times, the remote buttons you press and what they do, the IDs of the apps you use ClickMic with, the names of your audio devices, the languages you speak and how many characters you said. What you say or type is not in them. Old logs go to the Trash after seven days, or sooner if there are many.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). It is written so that a coding agent can follow it and check its own work.

## License and credit

ClickMic is based on SayAll by HD838A.

It is released under the [GNU General Public License v3.0](LICENSE.md). See [COPYRIGHT.md](COPYRIGHT.md) for copyright and the changes made, and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the other projects it builds on.

The 3D remotes and keyboards in the downloads and in the screenshots are the exception: they are not open source, and all rights are reserved. You may use them by running ClickMic. [COPYRIGHT.md](COPYRIGHT.md#3d-remotes) has the details.

ClickMic is not affiliated with or endorsed by SayAll or Xiaomi. Xiaomi is a trademark of its owner.
