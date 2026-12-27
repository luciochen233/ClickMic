#!/bin/zsh
# Check that a built ClickMic.app is complete, correctly named and safe to share.
set -euo pipefail

ROOT="${0:A:h:h}"
APP="${1:-$ROOT/dist/ClickMic.app}"
PLIST="$APP/Contents/Info.plist"
BINARY="$APP/Contents/MacOS/RemoteMic"
RESOURCES="$APP/Contents/Resources"
fail() { print -u2 "APP VERIFY FAIL: $1"; exit 1; }
value() { plutil -extract "$1" raw -o - "$PLIST" 2>/dev/null || true; }

[[ -x "$BINARY" ]] || fail "the program is missing"
plutil -lint -s "$PLIST"
[[ "$(value CFBundleIdentifier)" == com.luciochen.clickmic ]] || fail "unexpected app ID"
[[ "$(value CFBundleName)" == ClickMic ]] || fail "unexpected app name"
for key in NSBluetoothAlwaysUsageDescription NSMicrophoneUsageDescription NSAppleEventsUsageDescription; do
  [[ -n "$(value $key)" ]] || fail "$key is missing"
done
for file in AppIcon.icns AppIcons/{standard,dark}.png \
  StatusIcon{,Active}Template{,@2x}.png Fonts/{OFL.txt,oxanium-semibold.ttf} \
  Onboarding/{system-fn,wechat-app-shortcuts,feishu-settings-remove-shortcuts}-{light,dark}.png \
  Onboarding/vokie-step-{1,2}-{light,dark}.png LICENSE.md COPYRIGHT.md THIRD_PARTY_NOTICES.md; do
  [[ -s "$RESOURCES/$file" ]] || fail "$file is missing"
done
# 3D remotes belong to the person who made them. They stay in that person's own folder.
models="$(find "$APP" -iname '*.usd*' -o -iname '*.scn' -o -iname 'remote.json' -o -iname 'Remotes' -o -iname '*remote-photo*')"
[[ -z "$models" ]] || fail "a 3D remote is inside the app: $models"
for file in "$RESOURCES"/*.lproj/*; do
  [[ "${file:t}" == (InfoPlist|Localizable).strings ]] || fail "unexpected file: ${file#$RESOURCES/}"
done
"$ROOT/scripts/verify-localizations.sh" "$RESOURCES"/*.lproj >/dev/null || fail "translations are invalid"

# Only macOS itself may be linked, and no local folder path may leak into the app.
if otool -L "$BINARY" | tail -n +2 | grep -vE '^\s+(/usr/lib/|/System/Library/)'; then
  fail "the program links to a library that is not part of macOS"
fi
# grep returns 1 when it finds nothing; a higher status means that the check itself failed.
leaks="$(LC_ALL=C grep -rlaF -e "$HOME/" -e "$ROOT/" "$APP" || [[ $? == 1 ]])" ||
  fail "could not search for local folder paths"
[[ -z "$leaks" ]] || fail "local folder path found in: $leaks"
codesign --verify --deep --strict "$APP" || fail "the signature is invalid"
entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
for entitlement in com.apple.security.device.audio-input com.apple.security.automation.apple-events; do
  [[ "$entitlements" == *"$entitlement"* ]] || fail "$entitlement is missing"
done
print "APP VERIFY PASS: $APP"
