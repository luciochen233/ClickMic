#!/bin/zsh
# Take a picture of a page of the app with example data. Opens no window and leaves your own ClickMic and its settings alone.
#
#   scripts/screenshot.sh buttons                  one page, in English
#   scripts/screenshot.sh history-own              also -empty or -off, with ClickMic's own voice typing
#   scripts/screenshot.sh voice zh-Hans dark       another language, dark mode
#   scripts/screenshot.sh setup de                 every page of the setup guide
#
# Pages: buttons button voice apps connection history settings statistics setup
# Keyboards: keyboard keyboard-key candysign candysign-key
# ClickMic's own voice typing: voice-empty voice-downloading voice-ready voice-error voice-recording voice-apple voice-qwen
# and voice-nano voice-cohere for the two models of Cohere Transcribe 2
# The pictures are written to .build/screenshots, and their names are printed.
# SettingsScreenshotRenderer.swift and OnboardingScreenshotRenderer.swift list more states. Set them as
# environment variables, for example REMOTE_MIC_SETTINGS_SCREENSHOT_CARD_SCENARIO=offline.
# REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL=60 scrolls the page down by 60 points.
# The remote is shown in 3D if you have the 3D files, see scripts/package-release.sh.
set -euo pipefail

ROOT="${0:A:h:h}" SCRIPT="${0:A}"
page="${1:-}" language="${2:-en}" look="${3:-light}"
usage() { sed -n '2,/^set /s/^# \{0,1\}//p' "$SCRIPT" >&2; exit 2; }
[[ -d "$ROOT/Resources/$language.lproj" && "$look" == (light|dark) ]] || usage

S=REMOTE_MIC_SETTINGS_SCREENSHOT
extra=()
case "$page" in
  buttons) section=mapping ;;
  button) section=mapping extra=(${S}_OPEN_ACTION_EDITOR=1) ;;
  keyboard) section=mapping extra=(${S}_KEYBOARD=keyboard104) ;;
  keyboard-key) section=mapping extra=(${S}_KEYBOARD=keyboard104 ${S}_KEYBOARD_KEY=delete_forward) ;;
  candysign) section=mapping extra=(${S}_KEYBOARD=candysign84) ;;
  candysign-key) section=mapping extra=(${S}_KEYBOARD=candysign84 ${S}_KEYBOARD_KEY=delete_forward) ;;
  voice) section=voiceInput ;;
  voice-empty) section=voiceInput extra=(${S}_LANGUAGES=empty) ;;
  voice-downloading) section=voiceInput extra=(${S}_LANGUAGES=downloading) ;;
  voice-ready) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_WORDS=1) ;;
  voice-error) section=voiceInput extra=(${S}_LANGUAGES=error) ;;
  voice-qwen) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_WORDS=1 ${S}_ENGINE=qwen3-asr) ;;
  voice-nano) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_WORDS=1 ${S}_ENGINE=cohere-transcribe) ;;
  voice-cohere) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_WORDS=1 ${S}_ENGINE=cohere-transcribe-2) ;;
  voice-apple) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_WORDS=1 ${S}_ENGINE=apple-speech) ;;
  voice-recording) section=voiceInput extra=(${S}_LANGUAGES=installed ${S}_RECOGNITION_MODE=recording ${S}_WORDS=1) ;;
  apps) section=applications extra=(${S}_APPLICATIONS_FIXTURE=1) ;;
  connection|statistics) section=$page ;;
  history) section=transcripts extra=(${S}_MIXED_HISTORY=1) ;;
  history-own) section=transcripts extra=(${S}_MIXED_HISTORY=1 ${S}_VOICE_TOOL=built_in) ;;
  history-own-empty) section=transcripts extra=(${S}_TRANSCRIPT_STATE=empty ${S}_VOICE_TOOL=built_in) ;;
  history-own-off) section=transcripts extra=(${S}_TRANSCRIPT_STATE=off ${S}_VOICE_TOOL=built_in) ;;
  settings) section=about ;;
  setup) section="" ;;
  *) usage ;;
esac

print -u2 "Building…"
log="$ROOT/.build/screenshots/build.log"
mkdir -p "${log:h}"
xcrun swift build --package-path "$ROOT" --disable-keychain --product RemoteMic > "$log" 2>&1 || {
  grep -E 'error:' "$log" >&2 || tail -20 "$log" >&2
  exit 1
}
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/home" "$work/out"

# Without an app around it, the program does not find its texts.
app="$work/ClickMic.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp "$ROOT/.build/debug/RemoteMic" "$app/MacOS/RemoteMic"
cp "$ROOT/Resources/Info.plist" "$app/Info.plist"
plutil -replace CFBundleIdentifier -string com.example.clickmic.screenshot "$app/Info.plist"
cp -R "$ROOT"/Resources/{*.lproj,*.png,AppIcons,Fonts,Onboarding} "$app/Resources/"
codesign --force --sign - "$work/ClickMic.app" 2>/dev/null
remotes="${CLICKMIC_REMOTES:-$(git -C "$ROOT" config clickmic.remotes || true)}"

if [[ "$page" == setup ]]; then
  O=REMOTE_MIC_ONBOARDING_SCREENSHOT
  settings=(${O}_DIR="$work/out" ${O}_LANGUAGE="$language" ${O}_APPEARANCE="$look")
else
  settings=(${S}_DIR="$work/out" ${S}_LANGUAGE="$language" ${S}_APPEARANCE="$look" ${S}_SECTION="$section")
  # Tall enough for the whole page.
  [[ "$page" != voice-* ]] || height=1520
  for default in SIZE=1080x${height:-790} CARD_SCENARIO=connected PERMISSIONS=all MOUSE_CLICK_ON_OK=on; do
    name="${S}_${default%%=*}"
    (( ${(P)+name} )) || settings+=("${S}_$default")
  done
fi
# A temporary home folder keeps the real settings and history out of the picture.
env HOME="$work/home" CFFIXED_USER_HOME="$work/home" REMOTE_MIC_REMOTES_FOLDER="${remotes:-$work/none}" \
  "${settings[@]}" "${extra[@]}" "$app/MacOS/RemoteMic" > "$work/log" 2>&1 || { tail -5 "$work/log" >&2; exit 1; }

pictures=("$work"/out/*.png(N))
(( ${#pictures} )) || { print -u2 "The app drew no picture."; tail -5 "$work/log" >&2; exit 1; }
for picture in $pictures; do
  name="$page-$language-$look"
  [[ "$page" != setup ]] || name="$name-${picture:t:r}"
  mv -f "$picture" "$ROOT/.build/screenshots/$name.png"
  print -- ".build/screenshots/$name.png"
done
