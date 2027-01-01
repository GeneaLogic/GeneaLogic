#!/usr/bin/env bash
#
# Check the `genea` inside a build of the app (slice 104): that it runs through a link from
# anywhere, is the app's version, and finds its resources; and that the app around it is
# signed as it should be.
#
# Usage:
#   scripts/embedded-cli-test.sh <path to GeneaLogic.app>
#
# macOS only. CI's app job runs it on the build it just tested.
#
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: scripts/embedded-cli-test.sh <GeneaLogic.app>" >&2; exit 1; }
app="$(cd "$1" && pwd)"
helper="$app/Contents/XPCServices/CommandLineToolInstaller.xpc"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAILED: $*" >&2; exit 1; }
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }

# As *Install Command Line Tool…* leaves it: a link in a folder that is on the PATH.
mkdir "$work/bin" "$work/elsewhere"
ln -s "$app/Contents/Helpers/genea" "$work/bin/genea"
cd "$work/elsewhere"
export PATH="$work/bin:$PATH"

expected="development build"
version="$(info GeneaLogicVersion)"
[ -z "$version" ] || expected="$version ($(info CFBundleVersion), $(info GeneaLogicCommit))"
actual="$(genea --version)" || fail "genea --version exited with $?"
[ "$actual" = "$expected" ] || fail "genea says \"$actual\", and the app is \"$expected\""
echo "ok: genea is the app's version ($actual)"

# The sample needs the spec and the page images, which are the app's resources.
genea sample "$work/Sample.genea" >/dev/null || fail "genea could not build the sample"
genea verify "$work/Sample.genea" >/dev/null || fail "the sample genea built is not clean"
echo "ok: genea finds its resources"

# With the engine linked in, not taken from a framework in the build folder, which Xcode does
# when the app's test target links the engine as well.
! otool -L "$app/Contents/Helpers/genea" | grep -q '@rpath/.*PackageProduct' \
  || fail "genea needs a framework from the build folder, which no other Mac has"
echo "ok: genea needs nothing outside the app"

# A build instrumented for coverage leaves a default.profraw wherever it is run.
[ -z "$(ls -A)" ] || fail "genea left something in the folder it was run from: $(ls -A)"
echo "ok: genea leaves nothing behind"

codesign --verify --deep --strict "$app" || fail "the app's signature is not valid"
sandboxed() {
  codesign --display --entitlements - --xml "$1" 2>/dev/null \
    | plutil -extract 'com\.apple\.security\.app-sandbox' raw - 2>/dev/null | grep -qx true
}
sandboxed "$app" || fail "the app is not sandboxed"
! sandboxed "$helper" || fail "the helper is sandboxed, so it can't make the link"
! sandboxed "$app/Contents/Helpers/genea" || fail "genea is sandboxed, so it can't open archives"
echo "ok: the app is signed, and only the app is sandboxed"
