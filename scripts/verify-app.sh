#!/bin/zsh
# Check that a built ClickMic.app is complete, correctly named and safe to share.
set -euo pipefail

ROOT="${0:A:h:h}"
APP="${1:-$ROOT/dist/ClickMic.app}"
PLIST="$APP/Contents/Info.plist"
BINARY="$APP/Contents/MacOS/RemoteMic"
HELPER="$APP/Contents/Helpers/clickmic-tinyasr"
RESOURCES="$APP/Contents/Resources"
fail() { print -u2 "APP VERIFY FAIL: $1"; exit 1; }
value() { plutil -extract "$1" raw -o - "$PLIST" 2>/dev/null || true; }

[[ -x "$BINARY" ]] || fail "the program is missing"
[[ -x "$HELPER" && "$(ls -A "${HELPER:h}")" == "${HELPER:t}" ]] || fail "Helpers must hold ${HELPER:t} and nothing else"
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
# The 3D remotes have their own license. They may only be in their own folder, complete and with that license.
REMOTES="$RESOURCES/Remotes"
models="$(find "$APP" -path "$REMOTES" -prune -o \( -iname '*.usd*' -o -iname '*.scn' -o -iname 'remote.json' -o -iname '*remote-photo*' \) -print)"
[[ -z "$models" ]] || fail "a 3D remote is in the wrong place: $models"
remotes="without 3D remotes"
if [[ -e "$REMOTES" ]]; then
  for file in LICENSE.md {rc001,rc003}/{remote.json,model.usdz}; do
    [[ -s "$REMOTES/$file" ]] || fail "Remotes/$file is missing"
  done
  extra="$(cd "$REMOTES" && find . -type f | grep -vE '^\./(LICENSE\.md|rc00[13]/(remote\.json|model\.usdz|sign-[a-z_]+\.png))$' || true)"
  [[ -z "$extra" ]] || fail "unexpected files in Remotes: $extra"
  remotes="with 3D remotes"
fi
for file in "$RESOURCES"/*.lproj/*; do
  [[ "${file:t}" == (InfoPlist|Localizable).strings ]] || fail "unexpected file: ${file#$RESOURCES/}"
done
"$ROOT/scripts/verify-localizations.sh" "$RESOURCES"/*.lproj >/dev/null || fail "translations are invalid"

# Both programs run on the same Macs, and only macOS itself may be linked.
autoload -Uz is-at-least
architecture="$(lipo -archs "$BINARY")"
for program in "$BINARY" "$HELPER"; do
  [[ "$(lipo -archs "$program")" == "$architecture" ]] || fail "${program:t} is not built for $architecture"
  minimum="$(vtool -show-build "$program" | awk '$1 == "minos" { print $2 }')"
  is-at-least "${minimum:-999}" "$(value LSMinimumSystemVersion)" || fail "${program:t} needs macOS ${minimum:-?}"
  if otool -L "$program" | tail -n +2 | grep -vE '^\s+(/usr/lib/|/System/Library/)'; then
    fail "${program:t} links to a library that is not part of macOS"
  fi
done
# No local folder path may leak into the app.
# grep returns 1 when it finds nothing; a higher status means that the check itself failed.
leaks="$(LC_ALL=C grep -rlaF -e "$HOME/" -e "$ROOT/" "$APP" || [[ $? == 1 ]])" ||
  fail "could not search for local folder paths"
[[ -z "$leaks" ]] || fail "local folder path found in: $leaks"
codesign --verify --deep --strict "$APP" || fail "the signature is invalid"
[[ "$(codesign -d --verbose "$HELPER" 2>&1)" == *flags=*runtime* ]] || fail "${HELPER:t} has no hardened runtime"
entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
for entitlement in com.apple.security.device.audio-input com.apple.security.automation.apple-events; do
  [[ "$entitlements" == *"$entitlement"* ]] || fail "$entitlement is missing"
done

# Say hello to the speech helper, see docs/speech-helper-protocol.md. The one for Intel Macs needs Rosetta here.
speech="speech helper not started, because this Mac cannot run it"
if [[ "$architecture" == "$(uname -m)" ]] || arch "-$architecture" /usr/bin/true 2>/dev/null; then
  answer=""
  coproc "$HELPER"
  # 21 bytes of JSON and no sound.
  printf '\x15\0\0\0\0\0\0\0{"op":"hello","id":1}' >&p
  read -r -t 20 -p answer || true
  kill $! 2>/dev/null || true
  field() { print -r -- "$answer" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
  [[ "$(field ok) $(field protocol) $(field engine)" == "true 1 tinyasr" ]] || fail "${HELPER:t} does not answer: $answer"
  speech="speech helper $(field version)"
fi
print "APP VERIFY PASS: $APP ($remotes, $speech)"
