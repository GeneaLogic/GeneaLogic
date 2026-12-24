#!/usr/bin/env bash
#
# Depend on GeneaLogicKit by URL, as the README tells people to, and run the README's
# example (slice 101). It takes the manifest and the code from the README itself, so it
# fails when either stops working, or when SwiftPM won't accept this repository by URL.
#
# The URL is pointed at a local snapshot of HEAD: uncommitted changes are not tested.
#
# Usage:
#   scripts/url-dependency-test.sh      # macOS, or inside a Linux container
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
URL="https://github.com/GeneaLogic/GeneaLogic.git"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# `safe.directory`, because CI's checkout belongs to another user inside its container.
snapshot="$tmp/GeneaLogic.git"
mkdir "$snapshot"
git -c safe.directory='*' -C "$REPO_ROOT" archive HEAD | tar -x -C "$snapshot"
git -C "$snapshot" init -q -b main
git -C "$snapshot" add -A
git -C "$snapshot" -c user.name=snapshot -c user.email=snapshot@example.invalid \
  -c commit.gpgsign=false commit -qm "Snapshot of HEAD"

# The Nth ```swift block of the README's "Use GeneaLogicKit" section.
readme_block() {
  awk -v want="$1" '
    /^## / { section = ($0 == "## Use GeneaLogicKit") }
    section && /^```swift$/ { n++; inside = 1; next }
    /^```$/ { inside = 0 }
    section && inside && n == want
  ' "$snapshot/README.md"
}

consumer="$tmp/TryKit"
mkdir -p "$consumer/Sources/TryKit" "$consumer/scans"
readme_block 1 > "$consumer/Sources/TryKit/main.swift"
readme_block 2 | sed "s#$URL#file://$snapshot#" > "$consumer/Package.swift"
echo "any bytes" > "$consumer/scans/census.tif"

grep -qF "file://$snapshot" "$consumer/Package.swift" \
  || { echo "the README's manifest does not depend on $URL" >&2; exit 1; }

cd "$consumer"
swift build
output="$(swift run --skip-build TryKit)"
echo "$output"
grep -q "^ART-.* 1920 census, Ward 3$" <<< "$output" \
  || { echo "the README's example did not find its artifact" >&2; exit 1; }
[ -f Research.genea/schema/genealogic-archive-1.0.md ] \
  || { echo "the archive has no copy of the format spec" >&2; exit 1; }
echo "GeneaLogicKit works as a URL dependency."
