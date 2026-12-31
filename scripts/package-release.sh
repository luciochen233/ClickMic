#!/bin/zsh
# Build the downloads for a release: one disk image for Apple silicon, one for Intel, and their checksums.
# They end up in dist/release. Commit first: a release has to match its source code.
#
# The downloads include the 3D remotes and keyboards. These are not open source and not in this repository.
# Tell Git once where they are:
#
#   git config clickmic.remotes /path/to/Remotes
#
#   CLICKMIC_REMOTES=<folder>      take them from another folder this time
#   CLICKMIC_WITHOUT_REMOTES=1     build downloads without them
set -euo pipefail

ROOT="${0:A:h:h}"
OUT="$ROOT/dist/release"
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$ROOT/Resources/Info.plist")"
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || { print -u2 "There are changes that are not committed."; exit 1; }

remotes=""
if [[ "${CLICKMIC_WITHOUT_REMOTES:-}" != 1 ]]; then
  remotes="${CLICKMIC_REMOTES:-$(git -C "$ROOT" config clickmic.remotes || true)}"
  [[ -s "$remotes/LICENSE.md" && -d "$remotes/rc001" && -d "$remotes/rc003" && -d "$remotes/keyboard104" && -d "$remotes/candysign84" ]] || {
    print -u2 "The 3D remotes and keyboards were not found${remotes:+ in $remotes}. Set their folder with: git config clickmic.remotes /path/to/Remotes"
    print -u2 "To build downloads without them, set CLICKMIC_WITHOUT_REMOTES=1."
    exit 1
  }
  [[ -z "$(git -C "$remotes" status --porcelain -- . 2>&1)" ]] || { print -u2 "The 3D remotes and keyboards have changes that are not committed, or are not in a Git repository."; exit 1; }
fi

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
rm -rf -- "$OUT"
mkdir -p "$OUT"
for variant in apple-silicon intel; do
  CLICKMIC_REMOTES="$remotes" CLICKMIC_BUILD_CHANNEL=release RELEASE_VARIANT=$variant "$ROOT/scripts/build-app.sh"
  stage="$work/$variant"
  mkdir "$stage"
  ditto "$ROOT/dist/ClickMic.app" "$stage/ClickMic.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "ClickMic $VERSION" -srcfolder "$stage" -fs HFS+ -format ULMO \
    "$OUT/ClickMic-$VERSION-$variant.dmg"
done
cd "$OUT"
shasum -a 256 *.dmg > SHA256SUMS.txt
hdiutil verify -quiet "ClickMic-$VERSION-apple-silicon.dmg"
hdiutil verify -quiet "ClickMic-$VERSION-intel.dmg"
print "Ready in $OUT, ${${remotes:+with the 3D models at commit $(git -C "$remotes" rev-parse --short HEAD)}:-without 3D models}:"
ls -lh "$OUT"
