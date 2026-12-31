#!/bin/zsh
# Build dist/ClickMic.app from this checkout. Needs Xcode 27 or later, and Rust for a speech helper.
#
#   RELEASE_VARIANT=intel           build for Intel Macs (macOS 13 or later)
#   CODE_SIGN_IDENTITY="..."        sign with your own certificate instead of ad hoc
#   APP_BUILD=<number>              override the build number
#   CLICKMIC_OUTPUT=<folder>        put ClickMic.app there instead of into dist
#   CLICKMIC_REMOTES=<folder>       put the 3D remotes and keyboards from this folder into the app
#   CLICKMIC_BUILD_CHANNEL=release  build for other people, see scripts/package-release.sh
set -euo pipefail

ROOT="${0:A:h:h}"
APP="${${CLICKMIC_OUTPUT:-$ROOT/dist}:A}/ClickMic.app"
SIGN="${CODE_SIGN_IDENTITY:--}"
VARIANT="${RELEASE_VARIANT:-apple-silicon}"
# Each variant has its own folder, so that both can be built at the same time.
BUILD="$ROOT/.build/app-$VARIANT"

case "$VARIANT" in
  apple-silicon) TRIPLE=arm64-apple-macosx14.0 MINIMUM=14.0 ICON=AppIcon.icns HELPERS=(tinyasr qwen3-asr cohere-transcribe) ;;
  intel) TRIPLE=x86_64-apple-macosx13.0 MINIMUM=13.0 ICON=AppIcon-intel.icns HELPERS=(tinyasr) ;;
  *) print -u2 "RELEASE_VARIANT must be apple-silicon or intel"; exit 1 ;;
esac
xcode="$(xcodebuild -version | awk 'NR == 1 { print int($2) }' || true)"
(( ${xcode:-0} >= 27 )) || {
  print -u2 "Building ClickMic needs Xcode 27 or later, on a Mac with Apple silicon."
  print -u2 "If it is installed, select it: sudo xcode-select --switch /Applications/Xcode.app"
  exit 1
}

# First, because it takes only seconds and says so if Rust is missing.
"$ROOT/scripts/build-speech-helper.sh" "$BUILD/helper"
(( ! ${HELPERS[(Ie)qwen3-asr]} )) || "$ROOT/scripts/build-qwen-helper.sh" "$BUILD/helper"
(( ! ${HELPERS[(Ie)cohere-transcribe]} )) || "$ROOT/scripts/build-cohere-helper.sh" "$BUILD/helper"

# The prefix map keeps this Mac's folder names out of the binary.
build_flags=(--package-path "$ROOT" --scratch-path "$BUILD" --disable-keychain -c release --triple "$TRIPLE"
  -Xswiftc -file-prefix-map -Xswiftc "$ROOT=." -Xcc "-ffile-prefix-map=$ROOT=.")
xcrun swift build "${build_flags[@]}" --product RemoteMic
BIN="$(xcrun swift build "${build_flags[@]}" --show-bin-path)/RemoteMic"

if [[ -e "$APP" ]]; then
  mv "$APP" "$HOME/.Trash/ClickMic.app.build-$(date +%Y%m%dT%H%M%S)-$$"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
RESOURCES="$APP/Contents/Resources"
copy() { ditto --norsrc --noextattr --noqtn --noacl "$1" "$2"; }

copy "$BIN" "$APP/Contents/MacOS/RemoteMic"
strip -S -x "$APP/Contents/MacOS/RemoteMic"
for helper in $HELPERS; do copy "$BUILD/helper/clickmic-$helper" "$APP/Contents/Helpers/clickmic-$helper"; done
copy "$ROOT/Resources/$ICON" "$RESOURCES/AppIcon.icns"
for item in AppIcons Fonts Onboarding StatusIconTemplate.png StatusIconTemplate@2x.png \
  StatusIconActiveTemplate.png StatusIconActiveTemplate@2x.png; do
  copy "$ROOT/Resources/$item" "$RESOURCES/$item"
done
for localization in "$ROOT"/Resources/*.lproj; do
  copy "$localization" "$RESOURCES/${localization:t}"
done
for document in LICENSE.md COPYRIGHT.md THIRD_PARTY_NOTICES.md; do
  copy "$ROOT/$document" "$RESOURCES/$document"
done

# The 3D remotes and keyboards are not open source and not in this repository. Only their finished files go in, with their license.
if [[ -n "${CLICKMIC_REMOTES:-}" ]]; then
  for item in LICENSE.md rc001 rc003 keyboard104 candysign84; do
    [[ -e "$CLICKMIC_REMOTES/$item" ]] || { print -u2 "$item is missing in $CLICKMIC_REMOTES"; exit 1; }
    copy "$CLICKMIC_REMOTES/$item" "$RESOURCES/Remotes/$item"
  done
  find "$RESOURCES/Remotes" -name .DS_Store -delete
fi

PLIST="$APP/Contents/Info.plist"
copy "$ROOT/Resources/Info.plist" "$PLIST"
plutil -replace LSMinimumSystemVersion -string "$MINIMUM" "$PLIST"
[[ -z "${APP_BUILD:-}" ]] || plutil -replace CFBundleVersion -string "$APP_BUILD" "$PLIST"
plutil -insert ClickMicBuildChannel -string "${CLICKMIC_BUILD_CHANNEL:-local}" "$PLIST"
if commit="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"; then
  dirty=false
  [[ -z "$(git -C "$ROOT" status --porcelain)" ]] || dirty=true
  plutil -insert ClickMicSourceCommit -string "$commit" "$PLIST"
  plutil -insert ClickMicSourceDirty -bool "$dirty" "$PLIST"
fi

find "$APP" -type d -exec chmod 755 {} +
find "$APP" -type f -exec chmod 644 {} +
chmod 755 "$APP/Contents/MacOS/RemoteMic" "$APP"/Contents/Helpers/*

# Programs inside the app are signed before the app itself.
timestamp=--timestamp
[[ "$SIGN" != - ]] || timestamp=--timestamp=none
for helper in $HELPERS; do
  codesign --force --options runtime $timestamp --sign "$SIGN" --identifier "com.luciochen.clickmic.$helper" \
    "$APP/Contents/Helpers/clickmic-$helper"
done
if [[ "$SIGN" == - && "${CLICKMIC_BUILD_CHANNEL:-local}" == release ]]; then
  # On other people's Macs, no other program may pass for ClickMic. macOS asks again after an update instead.
  codesign --force --timestamp=none --sign - --entitlements "$ROOT/Resources/app.entitlements" "$APP"
elif [[ "$SIGN" == - ]]; then
  # A fixed requirement lets macOS keep the granted permissions across local rebuilds.
  identifier="$(plutil -extract CFBundleIdentifier raw -o - "$PLIST")"
  codesign --force --timestamp=none --sign - \
    --requirements "=designated => identifier \"$identifier\"" \
    --entitlements "$ROOT/Resources/app.entitlements" "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN" \
    --entitlements "$ROOT/Resources/app.entitlements" "$APP"
fi
"$ROOT/scripts/verify-app.sh" "$APP"
print "Built: $APP"
