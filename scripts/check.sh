#!/bin/zsh
# Check a change. Prints one PASS or FAIL line per check, and CHECK PASS or CHECK FAIL at the end.
#
#   scripts/check.sh                everything
#   scripts/check.sh quick          rules and texts, takes a few seconds
#   scripts/check.sh tests app      only the checks you name
#
# rules   what may be in the repository and in the code
# texts   the English texts and all translations
# tests   all unit tests
# intel   builds dist/ClickMic.app for Intel Macs and inspects it
# app     builds dist/ClickMic.app for Apple silicon and inspects it
#
# The exit status is 0 only if every check passed. Full output: .build/check/<name>.log
set -uo pipefail

ROOT="${0:A:h:h}"
LOGS="$ROOT/.build/check"
cd "$ROOT" && mkdir -p "$LOGS" || exit 2

checks=("$@")
[[ "${*:-all}" != all ]] || checks=(rules texts tests intel app)
[[ "$*" != quick ]] || checks=(rules texts)
for name in $checks; do
  [[ "$name" == (rules|texts|tests|intel|app) ]] || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" >&2; exit 2; }
done

# Every file that is in the repository or would be added to it.
files() { git ls-files -z --cached --others --exclude-standard -- "$@" | while IFS= read -r -d '' file; do [[ ! -f "$file" ]] || print -rN -- "$file"; done; }
search() { files "${@:2}" | xargs -0 grep -nHIE -e "$1" /dev/null || true; }

check_rules() {
  local bad=0 found
  rule() { [[ -z "$found" ]] || { print -r -- "RULE $1"; print -r -- "$found" | sed 's/^/  /'; bad=1; }; }

  found="$(files | tr '\0' '\n' | grep -iE '\.(usd[azc]?|scn|p12|p8|pem|key|cer|mobileprovision|provisionprofile|dmg|pkg|zip)$|(^|/)(\.env[^/]*|remote\.json|[^/]*remote-photo[^/]*)$')"
  rule "3D remotes, signing files, secrets and built downloads stay out of the repository:"

  found="$(search 'URLSession|URLRequest|NSURLConnection|NWConnection|NWListener|CFSocket|WKWebView|import (Network|WebKit)$' 'Sources/*')"
  rule "The app stays offline. Remove the network code:"

  found="$(search '\.package\(' '*Package.swift' | grep -vE '\.package\(path: "Packages/[A-Za-z]+"\)' || true)"
  rule "The app has no outside packages:"

  found="$(files 'Sources/RemoteMic/*.swift' | xargs -0 perl -ne '
    while ($ARGV !~ /ScreenshotRenderer/ && /\b(Text|Button|Label|Toggle|Picker|Section|TextField|LabeledContent|Link|Menu)\("((?:[^"\\]|\\.)*)"/g) {
      my $text = $2;
      print "$ARGV:$.: \"$text\"\n" if $text =~ /[A-Za-z\x80-\xff]{2,}/ && $text !~ /^[a-z0-9]+([._][a-z0-9]+)+$/ && $text !~ /^\\\(/;
    }
    close ARGV if eof')"
  rule "Texts on screen belong in Resources/en.lproj. The code uses their keys:"

  found="$(search '/Users/[A-Za-z]|/private/tmp/' | grep -vE '/Users/test[/"]|^scripts/check\.sh:')"
  rule "Folder names from your own Mac do not belong in the repository:"

  found="$(for file in README.md README.zh-Hans.md COPYRIGHT.md; do grep -qE 'SayAll' "$file" && grep -q 'HD838A' "$file" || print -- "$file"; done)"
  rule "The credit to SayAll by HD838A is missing in:"

  found="$(for file in "${(@0)$(files '*.md')}"; do
    [[ -n "$file" ]] || continue
    grep -oE '\]\([^)]+\)|(src|href)="[^"]+"' "$file" | sed -E 's/^\]\(//; s/\)$//; s/^(src|href)="//; s/"$//; s/#.*//' | while IFS= read -r link; do
      [[ -z "$link" || "$link" == (http|https|mailto):* || -e "${file:h}/$link" ]] || print -r -- "$file: $link"
    done
  done)"
  rule "These links lead to files that do not exist:"

  found="$(for file in scripts/*.sh; do zsh -n "$file" 2>&1; done; ruby -c scripts/translations.rb 2>&1 >/dev/null)"
  rule "A script has a syntax error:"
  return $bad
}
check_texts() { ./scripts/verify-localizations.sh; }
check_tests() {
  swift test --disable-keychain || return 1
  # A run that found no tests is not a pass.
  grep -qE 'Test run with [1-9][0-9]* tests' "$LOGS/tests.log" || { print "No tests were run."; return 1; }
}
check_intel() { RELEASE_VARIANT=intel ./scripts/build-app.sh; }
check_app() { RELEASE_VARIANT=apple-silicon ./scripts/build-app.sh; }

# The lines that explain a failure, without the colors and warnings of the compiler.
reason() {
  local text lines
  text="$(sed -E $'s/\x1b(\\[[0-9;]*m|\\]8;;[^\\\\]*\\\\)//g' "$LOGS/$1.log")"
  if [[ "$1" == (rules|texts) ]]; then
    lines="$(print -r -- "$text" | head -40)"
  else
    lines="$(print -r -- "$text" | grep -E 'recorded an issue|(^|[: ])error: |Fatal error|Terminating app|unexpected signal|VERIFY FAIL|No tests were run' | grep -vE '^ *\||`- |SwiftCompile|error: (Process|fatalError|Build failed)' | awk '!seen[$0]++' | head -20)"
    [[ -n "$lines" ]] || lines="$(print -r -- "$text" | tail -20)"
  fi
  print -r -- "$lines" | sed "s#$ROOT/##g" | cut -c1-240 | sed 's/^/      /'
}

failed=()
for name in $checks; do
  start=$SECONDS log="$LOGS/$name.log" note=""
  if "check_$name" > "$log" 2>&1; then
    [[ "$name" != tests ]] || note=", $(grep -oE 'Test run with [0-9]+ tests' "$log" | tail -1 | grep -oE '[0-9]+') tests"
    print -- "PASS  $name ($((SECONDS - start))s$note)"
  else
    print -- "FAIL  $name ($((SECONDS - start))s), full output: ${log#$ROOT/}"
    reason "$name"
    [[ -z "${CI:-}" ]] || { print -- "::group::Full output of $name"; cat "$log"; print -- "::endgroup::"; }
    failed+=("$name")
  fi
done
(( ! ${#failed} )) || { print -- "CHECK FAIL: ${(j:, :)failed}"; exit 1; }
print -- "CHECK PASS: ${(j:, :)checks}"
