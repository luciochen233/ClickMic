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

Hold the voice button on the remote, speak, and your voice typing app turns it into text.

ClickMic is free and open source, and works without an account. Your voice, text and settings stay on your Mac. Your voice typing app may work online, so check its own privacy policy.

## What it does

- **Voice from the remote.** The remote's microphone is sent to a virtual microphone that any voice typing app can use if it lets you choose the microphone.
- **Backup microphone.** Use a Mac microphone when the remote isn't at hand: switched on by hand, only while an app is listening (needs a recent macOS), or always on. In the last two modes, pressing the remote's voice button switches to the remote.
- **Custom buttons.** Give every button except the voice button an action for a single press, a double press and a long press: keys, shortcuts, opening apps, scrolling, moving the pointer. Click a button on the 3D remote, or pick it from the table with all buttons.
- **Apps.** Go straight to an app's text field or scroll its page from the remote.
- **History.** Optionally keep the text and recordings of what you said, only for the apps you add.
- **9 languages.** English, German, Spanish, French, Brazilian Portuguese, Japanese, Korean, Simplified and Traditional Chinese. [Add yours](Translations/README.md) with the help of AI, without writing code.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/button.png" alt="The OK button is selected on the 3D remote, next to a list of actions"><br>Click a button on the remote and choose what it does on a single, double or long press.</td>
    <td width="50%"><img src="docs/screenshots/en/connection.png" alt="The Connection page with the 3D remote in dark mode"><br>Check the remote and choose the virtual microphone, here in dark mode.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/voice.png" alt="The Voice Typing page with a field to try it"><br>Pick your voice typing app and the key that starts it, then try it out.</td>
    <td width="50%"><img src="docs/screenshots/en/statistics.png" alt="The Statistics page with a usage calendar"><br>See how often you used the remote and how long you spoke.</td>
  </tr>
</table>

The screenshots show example data.

## What you need

To use ClickMic:

- A Mac with Apple silicon and macOS 14 or later, or an Intel Mac with macOS 13 or later
- Optional: Xiaomi Bluetooth Remote 2 (RC001) or 2 Pro (RC003). Without one, ClickMic uses your Mac's microphone, and you can add a remote later.
- A voice typing app, such as Typeless, Vokie or Qianwen Input
- A [virtual microphone](#virtual-microphone)

## Install

1. Install a [virtual microphone](#virtual-microphone).
2. Download ClickMic from the [latest release](https://github.com/luciochen233/ClickMic/releases/latest). Choose the **apple-silicon** file for a Mac with an Apple chip (M1 or later) and the **intel** file for an Intel Mac. Apple menu > About This Mac shows which one you have.
3. Open the file and drag ClickMic to Applications.
4. Open ClickMic. The first time, macOS blocks it, because it is not signed with a certificate from Apple. Open System Settings > Privacy & Security, scroll down and click **Open Anyway**.

The setup guide then walks you through the permissions and, if you have a remote, pairing and a voice test.

To update, quit ClickMic, download the new version and replace the old one. Your settings stay. macOS blocks the new version once as well and asks for the permissions again. If a permission is already in the list, remove it there first.

### Build it yourself

You need a Mac with Apple silicon and Xcode 27 or later. It was tested with Xcode 27.3, which needs macOS 26.6 or later. Open Xcode once so that it can finish its own setup. Then open the Terminal app and run these two commands, one after the other. They get the source, then build and install the app:

```bash
git clone https://github.com/luciochen233/ClickMic.git
```

```bash
cd ClickMic && ./scripts/install-app.sh
```

This puts ClickMic in the Applications folder of your home folder and opens it. An app you build yourself does not show the remote in 3D, because the 3D remotes are not open source. Everything else is the same.

To update later, run `git pull` in the same folder, then `./scripts/install-app.sh` again.

### For another Mac

Build the app without installing it. For an Intel Mac:

```bash
RELEASE_VARIANT=intel ./scripts/build-app.sh
```

For another Mac with Apple silicon:

```bash
./scripts/build-app.sh
```

Then copy `dist/ClickMic.app` to the Applications folder of the other Mac and open it there. macOS may block it the first time, as it does with a download.

### Permissions

macOS asks for these permissions. Without a remote you only need Input Monitoring and Microphone.

| Permission | Used for |
| --- | --- |
| Bluetooth | connecting to the remote and receiving its sound |
| Input Monitoring | reading the remote's buttons, and noticing your voice key when you use a Mac microphone |
| Accessibility | sending keys and shortcuts to other apps, finding their text fields and scroll areas, and reading what you said for History |
| Microphone | only for using a Mac microphone |
| Automation (System Events) | only for the button action that switches between light and dark mode |

Newer versions of macOS use another name for Accessibility: **Device Control and Data Access** in macOS 27.0 to 27.2, and **System & App Protection Override** from macOS 27.3.

### Signing

The scripts sign the app without a certificate ("ad hoc") and with a fixed app ID, so macOS keeps your permissions when you rebuild. The price is that macOS could mistake another program on your Mac for ClickMic if it is signed with the same ID. If you have a signing certificate, you can avoid this by putting `CODE_SIGN_IDENTITY="name of your certificate"` in front of the command.

The downloads have no certificate either, but they do not rely on the app ID, so no other program can pass for them. That is why macOS asks for the permissions again after an update.

## Virtual microphone

ClickMic sends the remote's voice to a virtual microphone, and your voice typing app listens to it. Install one of these:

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

Then choose it in two places: under **Virtual microphone** on ClickMic's Connection page, and as the microphone in your voice typing app. To remove the ClickMic driver, run `./scripts/uninstall-virtual-mic-driver.sh`.

## Your data

Everything is stored on your Mac:

- Settings and statistics: macOS preferences for `com.luciochen.clickmic`. You can export and import your settings as a `.clickmic` file.
- History: `~/Library/Application Support/ClickMic`. Saving starts once you turn it on and add an app.
- Logs: `~/Library/Logs/ClickMic`, plain text. They contain times, the remote buttons you press and what they do, the IDs of the apps you use ClickMic with and the names of your audio devices, but not what you say or type. Old logs go to the Trash after seven days, or sooner if there are many.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). It is written so that a coding agent can follow it and check its own work.

## License and credit

ClickMic is based on SayAll by HD838A.

It is released under the [GNU General Public License v3.0](LICENSE.md). See [COPYRIGHT.md](COPYRIGHT.md) for copyright and the changes made, and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the other projects it builds on.

The 3D remotes in the downloads and in the screenshots are the exception: they are not open source, and all rights are reserved. You may use them by running ClickMic. [COPYRIGHT.md](COPYRIGHT.md#3d-remotes) has the details.

ClickMic is not affiliated with or endorsed by SayAll or Xiaomi. Xiaomi is a trademark of its owner.
