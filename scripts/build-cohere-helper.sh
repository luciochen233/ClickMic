#!/bin/zsh
# Build the speech helper for Cohere Transcribe 2 into a folder. It runs on Apple silicon only: the model is
# computed on the graphics processor of these chips.
#
#   scripts/build-cohere-helper.sh dist/helpers
set -euo pipefail

ROOT="${0:A:h:h}"
output="${1:?Say in which folder to put the program}"
source="$ROOT/third_party/cohere-asr" build="$ROOT/.build/cohere-transcribe"
target=(-target arm64-apple-macosx14.0)

mkdir -p "$build/build" "$output"
# The program holds the text of its shaders and compiles them when it loads a model.
cat "$source/ops.h" "$source/gpu_kernels.h" "$source/shaders.metal" | xxd -i > "$build/build/shaders.h"
flags=(-c -O3 "${target[@]}" -Wall -Wextra -ffile-prefix-map="$ROOT"=.)
objects=() jobs=()
for file in "$source"/*.c "$source"/*.m; do
  object="$build/${file:t:r}.o"
  extra=()
  [[ "$file" != *.m ]] || extra=(-fobjc-arc -I"$build")
  xcrun clang "${flags[@]}" "${extra[@]}" "$file" -o "$object" &
  objects+=("$object") jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done

xcrun swiftc -O -swift-version 5 "${target[@]}" -file-prefix-map "$ROOT=." \
  -import-objc-header "$ROOT/helpers/cohere-transcribe/Bridge.h" \
  "$ROOT/helpers/cohere-transcribe/"*.swift "$ROOT/helpers/shared/Protocol.swift" "${objects[@]}" \
  -framework Foundation -framework Metal -o "$build/clickmic-cohere-transcribe"
strip -x "$build/clickmic-cohere-transcribe"
cp "$build/clickmic-cohere-transcribe" "$output/clickmic-cohere-transcribe"
print "$output/clickmic-cohere-transcribe"
