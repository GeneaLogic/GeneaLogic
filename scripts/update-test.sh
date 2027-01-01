#!/usr/bin/env bash
#
# Rehearse an update (slice 105): the app finds a newer version of itself, installs it and
# comes back. The newer one is served from this Mac and signed with a throwaway key, so
# the real feed and key are never touched.
#
# Usage:
#   scripts/update-test.sh                # opens the older app, to update by hand
#   scripts/update-test.sh --unattended   # installs on quit, by itself, and checks the result
#
# macOS only. Both versions are copies of one build with different Info.plists, under a
# bundle id of their own: the rehearsal has its own settings, recents and sandbox container,
# and your own are left alone. Each run starts as a first launch, so Sparkle asks about
# automatic checks on the second. Press Return in the terminal to end it and clean up.
#
set -euo pipefail

unattended=false
case "${1:-}" in
  "") ;;
  --unattended) unattended=true ;;
  *) echo "usage: scripts/update-test.sh [--unattended]" >&2; exit 1 ;;
esac

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
derived="$HOME/Library/Developer/GeneaLogicApp-DD"
work="$HOME/Library/Developer/GeneaLogicApp-UpdateTest"
sparkle="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
bundle_id="app.genealogic.GeneaLogic.UpdateTest"
app="$work/Applications/GeneaLogic.app"
port=8105
caches="$HOME/Library/Caches/$bundle_id"
container="$HOME/Library/Containers/$bundle_id"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

fail() { echo "FAILED: $*" >&2; exit 1; }
version_of() { /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1/Contents/Info.plist"; }
# By path: your own GeneaLogic has the same process name.
is_running() { pgrep -f "^$app/Contents/MacOS/GeneaLogic" >/dev/null; }

# Two would share the folder, the port and the app, and the first to end deletes them.
other="$(cat "$work/pid" 2>/dev/null || true)"
if [ -n "$other" ] && kill -0 "$other" 2>/dev/null; then
  fail "a rehearsal is already running (process $other)"
fi

# What the rehearsal's app keeps. macOS protects a container's own metadata, so what is left
# of it is an empty one.
forget() {
  defaults delete "$bundle_id" >/dev/null 2>&1 || true
  rm -rf "$caches" "$container/Data" 2>/dev/null || true
  rm -rf "$container" 2>/dev/null || true
}

server=
log=
cleanup() {
  if [ -n "$server" ]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  pkill -f "^$app/Contents/MacOS/GeneaLogic" 2>/dev/null || true
  # Or macOS may go on opening archives with it: the highest build number wins (slice 102).
  "$lsregister" -u "$app" 2>/dev/null || true
  forget
  rm -rf "$work"
  [ -z "$log" ] || rm -f "$log"
}
trap cleanup EXIT
rm -rf "$work"
mkdir -p "$work"
echo $$ >"$work/pid"

echo "Building the app…"
log="$(mktemp)"
xcodebuild -project "$root/GeneaLogicApp/GeneaLogicApp.xcodeproj" -scheme GeneaLogicApp \
  -derivedDataPath "$derived" -destination 'platform=macOS' \
  -packageAuthorizationProvider netrc -quiet build >"$log" 2>&1 \
  || { grep 'error:' "$log" >&2 || tail -20 "$log" >&2; fail "the app didn't build"; }
built="$derived/Build/Products/Debug/GeneaLogic.app"

mkdir -p "$work/Applications" "$work/disk" "$work/feed"

# The private key is 32 random bytes; its public half is what the older app trusts.
public_key="$(swift - "$work/private-key" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString()
  .write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
)"

codesign -d --entitlements - --xml "$built" 2>/dev/null \
  | sed "s/app\.genealogic\.GeneaLogic-/$bundle_id-/g" >"$work/entitlements.plist"

# stamp <where> <version> <build>
stamp() {
  ditto "$built" "$1"
  local plist="$1/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$bundle_id" "$plist"
  plutil -replace CFBundleShortVersionString -string "$2" "$plist"
  plutil -replace CFBundleVersion -string "$3" "$plist"
  plutil -replace GeneaLogicVersion -string "$2" "$plist"
  plutil -replace GeneaLogicCommit -string "rehearsal" "$plist"
  plutil -replace SUFeedURL -string "http://localhost:$port/appcast.xml" "$plist"
  plutil -replace SUPublicEDKey -string "$public_key" "$plist"
  plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking": true}' "$plist"
  codesign --force --sign - --entitlements "$work/entitlements.plist" "$1" 2>/dev/null
}

echo "Making 0.0.1 and 0.0.2…"
stamp "$app" 0.0.1 1
stamp "$work/disk/GeneaLogic.app" 0.0.2 2
ln -s /Applications "$work/disk/Applications"
hdiutil create -quiet -volname GeneaLogic -srcfolder "$work/disk" -format UDZO \
  "$work/feed/GeneaLogic-0.0.2.dmg"
# Or macOS would know two apps by this bundle id.
rm -rf "$work/disk"
printf '## What changed\n\n- This is a rehearsal. Nothing did.\n' \
  >"$work/feed/GeneaLogic-0.0.2.md"
"$sparkle/generate_appcast" --ed-key-file "$work/private-key" --embed-release-notes \
  --download-url-prefix "http://localhost:$port/" "$work/feed"
grep -q 'sparkle:edSignature' "$work/feed/appcast.xml" || fail "the update isn't signed"

(cd "$work/feed" && exec python3 -m http.server "$port" --bind localhost) \
  >"$work/server.log" 2>&1 &
server=$!

forget

if $unattended; then
  echo "Opening 0.0.1, to update by itself…"
  open -n "$app" --args -SUEnableAutomaticChecks YES -SUAutomaticallyUpdate YES
  for _ in $(seq 60); do
    grep -q 'GET /GeneaLogic-0.0.2.dmg' "$work/server.log" && break
    sleep 1
  done
  grep -q 'GET /GeneaLogic-0.0.2.dmg' "$work/server.log" \
    || { cat "$work/server.log"; fail "the app never downloaded the update"; }
  # It installs the update when the app quits, once it has unpacked and checked it.
  for _ in $(seq 120); do
    compgen -G "$caches/org.sparkle-project.Sparkle/Installation/*/*/GeneaLogic.app" \
      >/dev/null && break
    sleep 0.25
  done
  sleep 2
  osascript -e "tell application \"$app\" to quit"
  for _ in $(seq 60); do
    [ "$(version_of "$app" 2>/dev/null)" = 2 ] && break
    sleep 1
  done
  [ "$(version_of "$app")" = 2 ] || fail "the app is still $(version_of "$app") after quitting"
  codesign --verify --deep --strict "$app" || fail "the updated app's signature is not valid"
  echo "ok: 0.0.1 installed 0.0.2, which says $("$app/Contents/Helpers/genea" --version)"
  exit
fi

open -n "$app"
cat <<DONE

GeneaLogic 0.0.1 is open, and 0.0.2 is waiting for it.
Its genea:  "$app/Contents/Helpers/genea" --version
To open it again:  open "$app"
DONE
read -r -p "Press Return to end the rehearsal and delete it. "
