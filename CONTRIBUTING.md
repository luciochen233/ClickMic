# Contributing

This guide is written for coding agents and the people who work with them. Every step has a command that shows whether it worked.

## Before you start

You need a Mac with Apple silicon and Xcode 27 or later. `xcodebuild -version` has to print `Xcode 27` or higher in its first line. It was tested with Xcode 27.3, which needs macOS 26.6 or later. There is nothing else to install.

## How to work

1. Find the right place in the [map](#where-things-are). Read the file and its tests before you change it.
2. Make the smallest change that does the job. For a change in behavior, add a test that fails without it.
3. Run the quick check after every round of edits. It takes a few seconds:

   ```bash
   ./scripts/check.sh quick
   ```

4. Run the tests of the part you changed. `--filter` takes the name of a test suite or a test:

   ```bash
   swift test --disable-keychain --filter RemoteModelFileTests
   ```

5. If the change can be seen, take a picture, open it and look at it:

   ```bash
   ./scripts/screenshot.sh buttons
   ```

6. Before you say that you are done, run everything. This takes about five minutes:

   ```bash
   ./scripts/check.sh
   ```

You are done when the last line is `CHECK PASS: rules, texts, tests, intel, app` and the exit status is 0.

### Reading the result

There is one line per check:

```
PASS  rules (0s)
PASS  texts (1s)
FAIL  tests (24s), full output: .build/check/tests.log
      ✘ Test aCompleteRemoteIsLoaded() recorded an issue at RemoteModelTests.swift:326:9: …
CHECK FAIL: tests
```

| Exit status | Meaning |
| --- | --- |
| 0 | Every check passed |
| 1 | At least one check failed. The reasons are below its line, and the log has the rest |
| 2 | You asked for a check that does not exist |

To repeat only some checks, name them: `./scripts/check.sh tests app`. GitHub runs the same script for every pull request.

Report only what you ran. If a check failed or you skipped it, say so and paste its line.

## What each change needs

| You changed | Do this | Proof |
| --- | --- | --- |
| Behavior | Add or change a test in `Tests/RemoteMicTests` | The test fails without your change and passes with it |
| A text on screen | Change it in `Resources/en.lproj` and in the other 8 languages, as [Translations/README.md](Translations/README.md) shows | `./scripts/check.sh texts` passes |
| A page | Take pictures in English, German (long words) and Simplified Chinese, and one in dark mode | No text is cut off, and no raw names such as `settings.section.buttons` show up |
| Something that needs a newer macOS | Check for it with `if #available`. The Intel app runs on macOS 13, the other one on macOS 14 | `./scripts/check.sh intel app` passes |
| A script, or what goes into the app | Run the script | `./scripts/check.sh rules intel app` passes |
| Bluetooth, audio or buttons | Add a test, and ask a person to try it with a real remote | The test passes. Without a try, write "Not tested with a remote" |
| `README.md` | Make the same change in `README.zh-Hans.md` | `./scripts/check.sh rules` passes |

## Rules

`check.sh` tests these for you:

- **Texts:** no text on screen is written in the code. It has a key in `Resources/en.lproj`, a comment that says where it is used, and a translation in every language. The words come from `Translations/glossary.json`. The app is called ClickMic, and 巧麦 in Simplified Chinese.
- **Offline:** no network requests, and no outside packages.
- **Clean repository:** no 3D remotes, signing files, secrets, built apps or folder names from your own Mac.
- **Credit:** SayAll by HD838A stays named in both READMEs and in `COPYRIGHT.md`.

No script can test these. Read your diff once more for them:

- The log does not contain dictated text, typed text, device addresses or serial numbers.
- The app does not read another app's private files.
- No test was removed or made weaker to get a pass. Some tests compare parts of the source code. If you changed such a part on purpose, change the test with it and say so.
- There are no accounts and no tracking.

## What to leave to a person

Stop and ask before you do any of this:

- **Installing:** `install-app.sh` replaces the ClickMic this person uses and opens it. The two scripts for the virtual microphone, `install-virtual-mic-driver.sh` and `uninstall-virtual-mic-driver.sh`, need an administrator password.
- **Opening the app you built:** it asks for permissions and connects to the remote. Use `screenshot.sh` to see it.
- **Permissions and data:** do not change macOS permissions, and leave `~/Library/Application Support/ClickMic` alone.
- **Trying it for real:** pressing buttons on a remote, dictating, and listening with VoiceOver.
- **Publishing:** pushing to `main`, tags and releases.

## Where things are

| Part | Files in `Sources/RemoteMic` |
| --- | --- |
| Start, windows and menu bar | `RemoteMicApp.swift`, `RemoteMicRootView.swift`, `StatusItemPresentation.swift` |
| State that connects everything | `BridgeAppModel.swift` |
| Saved settings | `AppSettings.swift`, `MacConfigurationBackup.swift` |
| Pages | `SettingsView.swift`, `ButtonMappingViews.swift`, `VoiceInputSettingsView.swift`, `TranscriptHistorySection.swift` |
| Setup guide | `OnboardingView.swift`, `OnboardingFlow.swift` |
| Remote over Bluetooth | `XiaomiBluetoothBridge.swift`, `BluetoothLifecycle.swift`, `ATVVProtocol.swift` |
| Buttons of the remote | `HIDRemoteMonitor.swift`, `RemoteButtons.swift`, `RemoteButtonInteraction.swift` |
| Actions of the buttons | `KeyboardInjector.swift`, `ScrollRegionInjector.swift`, `MousePointerMotionController.swift` |
| Sound | `AudioOutput.swift`, `MacMicrophoneCapture.swift`, `VirtualMicrophone.swift` |
| Remote in 3D | `RemoteModelFile.swift`, `RemoteModel3D.swift`, `RemoteModelView.swift` |
| Log | `AppLogger.swift`, `DiagnosticEvent.swift` |

Tests are in `Tests/RemoteMicTests`, texts in `Resources/<language>.lproj`, and the word list and style in `Translations`. `swift test list --disable-keychain` prints the names of all tests.

## Commits and pull requests

- One topic per pull request. Leave unrelated files alone, also when a tool wants to reformat them.
- The first line of a commit says what is different now, for example "Keep the window buttons visible in full screen".
- Fill this in for the pull request:

  ```
  What is different:
  Why:
  Check: (paste the lines that ./scripts/check.sh printed)
  Pictures: (if a page changed)
  Not tested: (for example a real remote, dictation, an Intel Mac)
  ```

## Other commands

| Task | Command |
| --- | --- |
| Build | `swift build --disable-keychain` |
| Run all tests | `swift test --disable-keychain` |
| Build `dist/ClickMic.app` | `./scripts/build-app.sh` |
| Build `dist/ClickMic.app` for Intel Macs | `RELEASE_VARIANT=intel ./scripts/build-app.sh` |
| List texts that may not use the word list | `./scripts/translations.rb review de` |
| Redraw the icons | `swift scripts/generate-artwork.swift` |
| Build and install (ask first) | `./scripts/install-app.sh` |
| Build the downloads for a release | `./scripts/package-release.sh` |

`--disable-keychain` keeps SwiftPM from asking for access to your login keychain.

The downloads include the 3D remotes, which are not open source. Without their files, `package-release.sh` stops and says how to build downloads without them. Everything else in this guide works without them.

## License

By contributing, you agree to license your work under GPL-3.0-only.
