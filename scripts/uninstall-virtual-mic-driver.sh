#!/bin/zsh
# Remove the virtual microphone installed by install-virtual-mic-driver.sh. Asks for your password.
set -euo pipefail

DESTINATION=/Library/Audio/Plug-Ins/HAL/ClickMic.driver
[[ -d "$DESTINATION" ]] || { print "Not installed: $DESTINATION"; exit 0; }
[[ "$EUID" == 0 ]] || exec sudo "$0" "$@"
rm -rf -- "$DESTINATION"
print "Removed: $DESTINATION"
killall coreaudiod 2>/dev/null || print "Restart your Mac to finish."
