#!/bin/zsh
# Build ClickMic, install it in ~/Applications and open it.
#
#   CLICKMIC_APP_TARGET=/path/ClickMic.app   install somewhere else
#   CLICKMIC_DEFER_LAUNCH=1                  install without opening it
#
# The previous copy goes to the Trash. Settings and permissions are kept.
set -euo pipefail

ROOT="${0:A:h:h}"
TARGET="${CLICKMIC_APP_TARGET:-$HOME/Applications/ClickMic.app}"
[[ "$TARGET" == /*/ClickMic.app ]] || { print -u2 "The target must be a full path ending in ClickMic.app"; exit 1; }

# Each local install gets a higher build number, so the app can tell it was updated.
previous="$(plutil -extract CFBundleVersion raw -o - "$TARGET/Contents/Info.plist" 2>/dev/null || true)"
[[ "$previous" == <-> ]] || previous=0
APP_BUILD=$((previous + 1)) "$ROOT/scripts/build-app.sh"

running() {
  local pid program
  ps -axo pid=,comm= | while read -r pid program; do
    [[ "$program" != "$TARGET/Contents/MacOS/RemoteMic" ]] || print -- "$pid"
  done
}
for pid in $(running); do kill -TERM "$pid"; done
for attempt in {1..50}; do
  [[ -n "$(running)" ]] || break
  sleep 0.1
done
[[ -z "$(running)" ]] || { print -u2 "ClickMic is still running. Quit it and try again."; exit 1; }

mkdir -p "${TARGET:h}"
staged="$(mktemp -d "${TARGET:h}/.clickmic-stage.XXXXXX")"
trap 'rm -rf -- "$staged"' EXIT
ditto "$ROOT/dist/ClickMic.app" "$staged/ClickMic.app"
codesign --verify --deep --strict "$staged/ClickMic.app"
backup=""
if [[ -e "$TARGET" ]]; then
  backup="$HOME/.Trash/ClickMic.app.replaced-$(date +%Y%m%dT%H%M%S)-$$"
  mv "$TARGET" "$backup"
fi
if ! mv "$staged/ClickMic.app" "$TARGET"; then
  [[ -z "$backup" ]] || mv "$backup" "$TARGET"
  print -u2 "Installation failed; the previous copy was put back."
  exit 1
fi
print "Installed: $TARGET (build $((previous + 1)))"
[[ "${CLICKMIC_DEFER_LAUNCH:-0}" == 1 ]] || open -a "$TARGET"
