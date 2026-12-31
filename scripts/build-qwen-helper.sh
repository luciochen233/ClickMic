#!/bin/zsh
# Build the speech helper for Qwen3-ASR into a folder. It runs on Apple silicon only: without the fast
# instructions of these chips a sentence takes too long.
#
#   scripts/build-qwen-helper.sh dist/helpers
set -euo pipefail

ROOT="${0:A:h:h}"
output="${1:?Say in which folder to put the program}"
source="$ROOT/third_party/qwen-asr" build="$ROOT/.build/qwen3-asr"
target=(-target arm64-apple-macosx14.0)

mkdir -p "$build" "$output"
objects=() jobs=()
for file in "$source"/*.c; do
  object="$build/${file:t:r}.o"
  xcrun clang -c -O3 -ffast-math -DUSE_BLAS -DACCELERATE_NEW_LAPACK -w "${target[@]}" \
    -ffile-prefix-map="$ROOT"=. "$file" -o "$object" &
  objects+=("$object") jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done

xcrun swiftc -O -swift-version 5 "${target[@]}" -file-prefix-map "$ROOT=." \
  -import-objc-header "$ROOT/helpers/qwen3-asr/Bridge.h" "$ROOT/helpers/qwen3-asr/main.swift" "$ROOT/helpers/shared/Protocol.swift" \
  "${objects[@]}" \
  -framework Accelerate -o "$build/clickmic-qwen3-asr"
strip -x "$build/clickmic-qwen3-asr"
cp "$build/clickmic-qwen3-asr" "$output/clickmic-qwen3-asr"
print "$output/clickmic-qwen3-asr"
