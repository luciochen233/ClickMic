# Contributing

ClickMic is a Swift package with no outside dependencies. To build it you need a Mac with Apple silicon and Xcode 27 or later. It was tested with Xcode 27.3, which needs macOS 26.6 or later.

| Task | Command |
| --- | --- |
| Build | `swift build --disable-keychain` |
| Test | `swift test --disable-keychain` |
| Check all texts and translations | `./scripts/verify-localizations.sh` |
| Build `dist/ClickMic.app` | `./scripts/build-app.sh` |
| Build `dist/ClickMic.app` for Intel Macs | `RELEASE_VARIANT=intel ./scripts/build-app.sh` |
| Build and install | `./scripts/install-app.sh` |
| Build the downloads for a release | `./scripts/package-release.sh` |
| Redraw icons | `swift scripts/generate-artwork.swift` |

`--disable-keychain` keeps SwiftPM from asking for access to your login keychain.

The app runs on macOS 14 or later, and the Intel version on macOS 13 or later. Don't use anything newer without checking for it first, and build both versions before you send a change.

## Guidelines

- Never write on-screen text in the code. Add it to `Resources/en.lproj` with a comment that says where it is used, take the words from `Translations/glossary.json`, and update the other languages with the help of AI. [Translations/README.md](Translations/README.md) shows how. The app is called ClickMic, and 巧麦 in Simplified Chinese.
- Keep the app offline: no accounts, tracking or network requests.
- Never write dictated text, typed text, device addresses or serial numbers to the log.
- Never read another app's private files.
- Changes to audio, Bluetooth or button handling need a test, and a try with a real remote if you have one.
- By contributing, you agree to license your work under GPL-3.0-only.
