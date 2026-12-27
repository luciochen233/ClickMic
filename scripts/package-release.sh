#!/bin/zsh
# Build the downloads for a release: one disk image for Apple silicon, one for Intel, and their checksums.
# They end up in dist/release. Commit first: a release has to match its source code.
set -euo pipefail

ROOT="${0:A:h:h}"
OUT="$ROOT/dist/release"
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$ROOT/Resources/Info.plist")"
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || { print -u2 "There are changes that are not committed."; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
rm -rf -- "$OUT"
mkdir -p "$OUT"
for variant in apple-silicon intel; do
  CLICKMIC_BUILD_CHANNEL=release RELEASE_VARIANT=$variant "$ROOT/scripts/build-app.sh"
  stage="$work/$variant"
  mkdir "$stage"
  ditto "$ROOT/dist/ClickMic.app" "$stage/ClickMic.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "ClickMic $VERSION" -srcfolder "$stage" -fs HFS+ -format ULFO \
    "$OUT/ClickMic-$VERSION-$variant.dmg"
done
cd "$OUT"
shasum -a 256 *.dmg > SHA256SUMS.txt
hdiutil verify -quiet "ClickMic-$VERSION-apple-silicon.dmg"
hdiutil verify -quiet "ClickMic-$VERSION-intel.dmg"
print "Ready in $OUT:"
ls -lh "$OUT"
