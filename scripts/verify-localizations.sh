#!/bin/zsh
# Check the texts of every language. verify-app.sh runs the same check on the built app.
set -euo pipefail

ROOT="${0:A:h:h}"
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  print -u2 "usage: ${0:t} [LOCALIZATION_DIRECTORY ...]"
  exit 0
fi

folders=("$@")
(( ${#folders} )) || folders=("$ROOT"/Resources/*.lproj(N))
(( ${#folders} )) || { print -u2 "no localization directories to verify"; exit 1; }
for folder in "${folders[@]}"; do
  for table in InfoPlist Localizable; do
    [[ -f "$folder/$table.strings" ]] || { print -u2 "missing $table.strings: $folder"; exit 1; }
    plutil -lint -s "$folder/$table.strings"
  done
done
"$ROOT/scripts/translations.rb" check "${folders[@]}"

print "LOCALIZATION VERIFY PASS: ${#folders} directories"
