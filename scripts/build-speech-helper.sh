#!/bin/zsh
# Build the speech helper, helpers/tinyasr, into a folder. Needs Rust 1.88 or later.
#
#   scripts/build-speech-helper.sh dist/helper
#   RELEASE_VARIANT=intel scripts/build-speech-helper.sh dist/helper
set -euo pipefail

ROOT="${0:A:h:h}"
output="${1:?Say in which folder to put the program}"
fail() { print -u2 "The speech helper needs Rust: $1"; exit 1; }

case "${RELEASE_VARIANT:-apple-silicon}" in
  apple-silicon) target=aarch64-apple-darwin minimum=14.0 ;;
  intel) target=x86_64-apple-darwin minimum=13.0 ;;
  *) print -u2 "RELEASE_VARIANT must be apple-silicon or intel"; exit 1 ;;
esac

# Rust from rustup comes first, because the one from Homebrew cannot build for Intel Macs.
path+=("$HOME/.cargo/bin" /opt/homebrew/opt/rustup/bin)
if rustc="$(rustup which rustc 2>/dev/null)" && cargo="$(rustup which cargo 2>/dev/null)"; then
  :
else
  rustc="$(command -v rustc)" && cargo="$(command -v cargo)" || fail "install it from https://rustup.rs"
fi
version="$("$rustc" --version 2>/dev/null | awk '{ print $2 }')" || fail "set it up with: rustup default stable"
autoload -Uz is-at-least
is-at-least 1.88 "${version%%-*}" || fail "version 1.88 or later. This is $version, update it with: rustup update"
[[ -d "$("$rustc" --print target-libdir --target "$target")" ]] || fail "run this once: rustup target add $target"

# The prefix maps keep this Mac's folder names out of the program. The last one that fits counts.
# TinyASR has a field that only its C interface reads.
flags=("--remap-path-prefix=$HOME=home" "--remap-path-prefix=$ROOT=." -Adead_code)
build="$ROOT/.build/speech-helper"
# Apple's strip does it below. The one that comes with Rust does not run in every installation.
RUSTC="$rustc" MACOSX_DEPLOYMENT_TARGET="$minimum" CARGO_ENCODED_RUSTFLAGS="${(pj:\x1f:)flags}" \
  CARGO_PROFILE_RELEASE_STRIP=none \
  "$cargo" build --release --locked --offline --quiet --target "$target" --target-dir "$build" \
  --manifest-path "$ROOT/helpers/tinyasr/Cargo.toml"

mkdir -p "$output"
cp "$build/$target/release/clickmic-tinyasr" "$output/clickmic-tinyasr"
xcrun strip "$output/clickmic-tinyasr"
print "$output/clickmic-tinyasr"
