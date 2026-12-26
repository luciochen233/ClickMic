#!/bin/zsh
# Build dist/ClickMic.driver, a virtual microphone based on BlackHole.
# Needs Xcode and an internet connection. Install it with install-virtual-mic-driver.sh.
set -euo pipefail

ROOT="${0:A:h:h}"
# Keep this revision in step with THIRD_PARTY_NOTICES.md.
BLACKHOLE_TAG=v0.7.1
BLACKHOLE_COMMIT=e2b22aaaba4e507a097131704bf96dabc004d9cf
SOURCE="$ROOT/.build/virtual-mic-driver/BlackHole"
PATCH="$ROOT/third_party/blackhole/blackhole-device-usb.patch"
OUTPUT="$ROOT/dist/ClickMic.driver"
BUNDLE_ID=com.luciochen.clickmic.driver
SIGN="${CODE_SIGN_IDENTITY:--}"

case "${RELEASE_VARIANT:-apple-silicon}" in
  apple-silicon) ARCH=arm64 MINIMUM=14.0 ;;
  intel) ARCH=x86_64 MINIMUM=13.0 ;;
  *) print -u2 "RELEASE_VARIANT must be apple-silicon or intel"; exit 1 ;;
esac
xcodebuild -version >/dev/null || {
  print -u2 "Building the driver needs Xcode."
  print -u2 "If it is installed, select it: sudo xcode-select --switch /Applications/Xcode.app"
  exit 1
}
fail() { print -u2 "DRIVER VERIFY FAIL: $1"; exit 1; }
copy() { ditto --norsrc --noextattr --noqtn --noacl "$1" "$2"; }

for old in "${SOURCE:h}" "$OUTPUT"; do
  [[ ! -e "$old" ]] || mv "$old" "$HOME/.Trash/${old:t}.build-$(date +%Y%m%dT%H%M%S)-$$"
done
mkdir -p "${SOURCE:h}" "${OUTPUT:h}"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$BLACKHOLE_TAG" \
  https://github.com/ExistentialAudio/BlackHole.git "$SOURCE"
[[ "$(git -C "$SOURCE" rev-parse HEAD)" == "$BLACKHOLE_COMMIT" ]] || {
  print -u2 "Unexpected BlackHole revision; expected $BLACKHOLE_COMMIT"; exit 1
}
git -C "$SOURCE" apply "$PATCH"

# BlackHole's license keeps its name and logo for official builds, so the driver uses ClickMic's.
# kDriver_Name also sets the device ID, ClickMic2ch_UID, that the app looks for.
definitions='$GCC_PREPROCESSOR_DEFINITIONS kDriver_Name=\"ClickMic\" kDevice_Name=\"ClickMic\"'
definitions+=' kManufacturer_Name=\"ClickMic\" kPlugIn_Icon=\"ClickMic.icns\"'
definitions+=" kPlugIn_BundleID=\\\"$BUNDLE_ID\\\" kNumber_Of_Channels=2"
xcodebuild -quiet -project "$SOURCE/BlackHole.xcodeproj" -target BlackHole -configuration Release \
  -sdk macosx ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET="$MINIMUM" \
  CODE_SIGNING_ALLOWED=NO PRODUCT_NAME=ClickMic PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  GCC_PREPROCESSOR_DEFINITIONS="$definitions" build

copy "$SOURCE/build/Release/ClickMic.driver" "$OUTPUT"
BINARY="$OUTPUT/Contents/MacOS/ClickMic"
RESOURCES="$OUTPUT/Contents/Resources"
strip -S "$BINARY"
# macOS shows a device icon as it is, so this is the icon that already has rounded corners.
rm -f -- "$RESOURCES"/{BlackHole.icns,README.md,CHANGELOG.md,VERSION}
copy "$ROOT/Resources/AppIcon-intel.icns" "$RESOURCES/ClickMic.icns"
# GPL-3.0 asks a modified version to say that it was changed, by whom and when.
copy "$PATCH" "$RESOURCES/CHANGES.patch"
plutil -insert NSHumanReadableCopyright -string \
  "BlackHole © 2019–2026 Existential Audio Inc. Modified by the SayAll and ClickMic contributors. Licensed under GPL-3.0, with no warranty." \
  "$OUTPUT/Contents/Info.plist"
sign_flags=(--force --deep --sign "$SIGN")
if [[ "$SIGN" == - ]]; then sign_flags+=(--timestamp=none); else sign_flags+=(--options runtime --timestamp); fi
codesign "${sign_flags[@]}" "$OUTPUT"

codesign --verify --deep --strict "$OUTPUT"
[[ "$(lipo -archs "$BINARY")" == "$ARCH" ]] || fail "unexpected architecture"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$OUTPUT/Contents/Info.plist")" == "$BUNDLE_ID" ]] ||
  fail "unexpected driver ID"
grep -aFq 'ClickMic%ich_UID' "$BINARY" || fail "the device ID is not the one the app looks for"
if grep -aFq -e 'Existential Audio' -e BlackHole.icns "$BINARY"; then
  fail "the program still uses BlackHole's maker name or icon"
fi
[[ -s "$RESOURCES/ClickMic.icns" ]] || fail "the icon is missing"
[[ "$(ls "$RESOURCES")" == $'CHANGES.patch\nClickMic.icns\nLICENSE' ]] || fail "unexpected files in the driver"
grep -Fq 'GNU GENERAL PUBLIC LICENSE' "$RESOURCES/LICENSE" || fail "BlackHole's license is missing"
print "Built: $OUTPUT"
print "Next: scripts/install-virtual-mic-driver.sh"
