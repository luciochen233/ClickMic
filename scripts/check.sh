#!/bin/zsh
# Check a change. Prints one PASS or FAIL line per check, and CHECK PASS or CHECK FAIL at the end.
#
#   scripts/check.sh                everything
#   scripts/check.sh quick          rules and texts, takes a few seconds
#   scripts/check.sh tests app      only the checks you name
#
# rules   what may be in the repository and in the code
# texts   the English texts and all translations
# tests   the unit tests of the app
# voice   the unit tests of Packages/VoiceTyping
# helper  the unit tests of helpers/tinyasr, skipped if Rust is not installed
# intel   builds dist/intel/ClickMic.app for Intel Macs and inspects it, needs Rust
# app     builds dist/ClickMic.app for Apple silicon and inspects it, needs Rust
#
# The exit status is 0 only if every check passed. Full output: .build/check/<name>.log
set -uo pipefail

ROOT="${0:A:h:h}"
LOGS="$ROOT/.build/check"
SKIP=77
cd "$ROOT" && mkdir -p "$LOGS" || exit 2

# The checks of one lane run one after the other, the lanes at the same time. Each lane has its own build folders.
lanes=("rules texts" "tests app" "voice helper intel")
all=(${=lanes})
checks=("$@")
[[ "${*:-all}" != all ]] || checks=($all)
[[ "$*" != quick ]] || checks=(rules texts)
for name in $checks; do
  (( ${all[(Ie)$name]} )) || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" >&2; exit 2; }
done

# Every file that is in the repository or would be added to it.
files() { git ls-files -z --cached --others --exclude-standard -- "$@" | while IFS= read -r -d '' file; do [[ ! -f "$file" ]] || print -rN -- "$file"; done; }
search() { files "${@:2}" | xargs -0 grep -nHIE -e "$1" /dev/null || true; }

check_rules() {
  local bad=0 found
  rule() { [[ -z "$found" ]] || { print -r -- "RULE $1"; print -r -- "$found" | sed 's/^/  /'; bad=1; }; }

  found="$(files | tr '\0' '\n' | grep -iE '\.(usd[azc]?|scn|tzf|onnx|p12|p8|pem|key|cer|mobileprovision|provisionprofile|dmg|pkg|zip)$|(^|/)(\.env[^/]*|remote\.json|keyboard\.json|tinylid\.bin|[^/]*remote-photo[^/]*)$')"
  rule "3D remotes and keyboards, speech models, signing files, secrets and built downloads stay out of the repository:"

  # The app may name URLSessionModelTransport, the type in ModelDownload.swift.
  found="$(search 'URLSession([^M]|M[^o]|$)|URLRequest|NSURLConnection|NWConnection|NWListener|CFSocket|WKWebView|import (Network|WebKit)$|std::net|(Tcp|Udp|Unix)(Stream|Listener|Socket|Datagram)' \
    'Sources/*' 'Packages/*/Sources/*' 'helpers/*' 'third_party/*' | grep -v '^Packages/VoiceTyping/Sources/VoiceTyping/Models/ModelDownload\.swift:')"
  rule "Only ModelDownload.swift goes online, and only for a language that a person added. Remove the network code:"

  found="$(search '\.package\(' '*Package.swift' | grep -vE '\.package\(path: "Packages/[A-Za-z]+"\)' || true; search '^source = ' '*Cargo.lock')"
  rule "The app has no outside packages:"

  found="$(files 'Sources/RemoteMic/*.swift' 'Packages/*/Sources/*.swift' | xargs -0 perl -ne '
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
# A run that found no tests is not a pass.
swift_tests() {
  xcrun swift test --package-path "$2" --disable-keychain || return 1
  grep -qE 'Test run with [1-9][0-9]* tests' "$LOGS/$1.log" || { print "No tests were run."; return 1; }
}
check_tests() { swift_tests tests "$ROOT"; }
check_voice() { swift_tests voice "$ROOT/Packages/VoiceTyping"; }
check_helper() {
  # The same places as in build-speech-helper.sh.
  path+=("$HOME/.cargo/bin" /opt/homebrew/opt/rustup/bin)
  command -v cargo >/dev/null || return $SKIP
  cargo test --locked --manifest-path "$ROOT/helpers/tinyasr/Cargo.toml"
}
check_intel() { RELEASE_VARIANT=intel CLICKMIC_OUTPUT="$ROOT/dist/intel" ./scripts/build-app.sh; }
check_app() { RELEASE_VARIANT=apple-silicon ./scripts/build-app.sh; }

# The lines that explain a failure, without the colors and warnings of the compiler.
reason() {
  local text lines
  text="$(sed -E $'s/\x1b(\\[[0-9;]*m|\\]8;;[^\\\\]*\\\\)//g' "$LOGS/$1.log")"
  if [[ "$1" == (rules|texts) ]]; then
    lines="$(print -r -- "$text" | head -40)"
  else
    lines="$(print -r -- "$text" | grep -E 'recorded an issue|(^|[: ])error(\[E[0-9]+\])?: |Fatal error|Terminating app|unexpected signal|VERIFY FAIL|No tests were run|panicked at|needs Rust' | grep -vE '^ *\||`- |SwiftCompile|error: (Process|fatalError|Build failed)' | awk '!seen[$0]++' | head -20)"
    [[ -n "$lines" ]] || lines="$(print -r -- "$text" | tail -20)"
  fi
  print -r -- "$lines" | sed "s#$ROOT/##g" | cut -c1-240 | sed 's/^/      /'
}

run() {
  local name="$1" start=$SECONDS log="$LOGS/$1.log" note="" result
  "check_$name" > "$log" 2>&1
  result=$?
  print -- $result > "$results/$name"
  if (( result == SKIP )); then
    print -- "SKIP  $name: Rust is not installed"
  elif (( ! result )); then
    [[ "$name" != (tests|voice) ]] || note=", $(grep -oE 'Test run with [0-9]+ tests' "$log" | tail -1 | grep -oE '[0-9]+') tests"
    print -- "PASS  $name ($((SECONDS - start))s$note)"
  else
    # In one piece, so that the lines of two lanes do not mix.
    print -r -- "$(
      print -- "FAIL  $name ($((SECONDS - start))s), full output: ${log#$ROOT/}"
      reason "$name"
      [[ -z "${CI:-}" ]] || { print -- "::group::Full output of $name"; cat "$log"; print -- "::endgroup::"; }
    )"
  fi
}

# Each run keeps its own results, so that a quick check can run next to a long one.
results="$(mktemp -d)" || exit 2
trap 'rm -rf -- "$results"' EXIT
for lane in $lanes; do
  (
    # In the background, a script would not stop with Control-C.
    trap true INT; trap - INT
    for name in ${=lane}; do (( ! ${checks[(Ie)$name]} )) || run "$name"; done
  ) &
done
wait

passed=() failed=()
for name in $checks; do
  case "$(cat "$results/$name" 2>/dev/null)" in
    0) passed+=("$name") ;;
    $SKIP) ;;
    *) failed+=("$name") ;;
  esac
done
(( ! ${#failed} )) || { print -- "CHECK FAIL: ${(j:, :)failed}"; exit 1; }
(( ${#passed} )) || { print -- "CHECK FAIL: nothing was checked"; exit 1; }
print -- "CHECK PASS: ${(j:, :)passed}"
