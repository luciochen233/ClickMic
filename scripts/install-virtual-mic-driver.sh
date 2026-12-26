#!/bin/zsh
# Install the virtual microphone built by build-virtual-mic-driver.sh. Asks for your password.
set -euo pipefail

ROOT="${0:A:h:h}"
SOURCE="$ROOT/dist/ClickMic.driver"
DESTINATION=/Library/Audio/Plug-Ins/HAL/ClickMic.driver

[[ -d "$SOURCE" ]] || { print -u2 "Run scripts/build-virtual-mic-driver.sh first."; exit 1; }
codesign --verify --deep --strict "$SOURCE"
[[ "$(file -b "$SOURCE/Contents/MacOS/ClickMic")" == *"$(uname -m)"* ]] || {
  print -u2 "This driver was built for another kind of Mac. See RELEASE_VARIANT in the README."; exit 1
}
[[ "$EUID" == 0 ]] || exec sudo "$0" "$@"

if [[ -e "$DESTINATION" || -L "$DESTINATION" ]]; then
  print -u2 "Already installed: $DESTINATION"
  print -u2 "To replace it, run scripts/uninstall-virtual-mic-driver.sh first."
  exit 1
fi
if ! { ditto --norsrc --noextattr --noqtn --noacl "$SOURCE" "$DESTINATION" &&
  chown -R root:wheel "$DESTINATION" && chmod -R u=rwX,go=rX "$DESTINATION" &&
  codesign --verify --deep --strict "$DESTINATION"; }; then
  rm -rf -- "$DESTINATION"
  print -u2 "Installation failed; nothing was left behind."
  exit 1
fi
print "Installed: $DESTINATION"
killall coreaudiod 2>/dev/null || print "Restart your Mac to load the driver."
print "In ClickMic, refresh the audio devices, then select ClickMic."
