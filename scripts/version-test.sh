#!/usr/bin/env bash
#
# Check scripts/version.sh in throwaway repositories (slice 102). CI runs it on Linux.
#
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/version.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

git() {
  command git -c user.name=test -c user.email=test@example.invalid \
    -c commit.gpgsign=false -c tag.gpgsign=false "$@"
}
commit() { git commit -q --allow-empty -m "$1"; }

# expect <what> <expected> [options…]; HASH in the expected text is HEAD's.
expect() {
  local what="$1" expected="${2//HASH/$(git rev-parse --short=7 HEAD)}"; shift 2
  local actual; actual="$(scripts/version.sh "$@" 2>&1 | tr '\n' ' ' | sed 's/ $//')" || true
  if [ "$actual" = "$expected" ]; then echo "ok    $what"; else
    echo "FAIL  $what: expected '$expected', got '$actual'"; failures=$((failures + 1)); fi
}
# refuse <what> <words its message has> [options…]
refuse() {
  local what="$1" words="$2" output; shift 2
  if output="$(scripts/version.sh "$@" 2>&1)"; then
    echo "FAIL  $what: it said '$output'"; failures=$((failures + 1))
  elif [[ "$output" != *"$words"* ]]; then
    echo "FAIL  $what: refused with '$output'"; failures=$((failures + 1))
  else echo "ok    $what"; fi
}

mkdir -p "$tmp/repo/scripts" && cd "$tmp/repo"
cp "$SCRIPT" scripts/
command git init -q -b main .
git add -A && commit one
expect "no tag" "0.0.0 (1, HASH)"
refuse "a release with no tag" "needs a tag" --release

git tag notes-2026 && git tag v9.9.9 && git tag 9.9
expect "tags that aren't versions" "0.0.0 (1, HASH)"

git tag 0.1.0
expect "on a tag" "0.1.0 (1, HASH)"
expect "a release" "0.1.0 (1, HASH)" --release
expect "for xcodebuild" \
  "MARKETING_VERSION=0.1.0 CURRENT_PROJECT_VERSION=1 GENEALOGIC_VERSION=0.1.0 GENEALOGIC_COMMIT=HASH" --xcode
expect "for the environment" \
  "GENEALOGIC_VERSION=0.1.0 GENEALOGIC_BUILD=1 GENEALOGIC_COMMIT=HASH" --env

touch new-file
expect "an untracked file" "0.1.0 (1, HASH-modified)"
refuse "a release with uncommitted changes" "uncommitted" --release
git config status.showUntrackedFiles no
refuse "an untracked file that git is set to hide" "uncommitted" --release
git config --unset status.showUntrackedFiles
refuse "a refused release doesn't build" "uncommitted" --release --env -- touch built
[ ! -e built ] || { echo "FAIL  the refused build ran"; failures=$((failures + 1)); }
rm new-file

expect "a build, stamped by its arguments" \
  "built MARKETING_VERSION=0.1.0 CURRENT_PROJECT_VERSION=1 GENEALOGIC_VERSION=0.1.0 GENEALOGIC_COMMIT=HASH" \
  --xcode -- echo built
expect "a build, stamped by its environment" "0.1.0 1 HASH a b" \
  --release --env -- sh -c 'echo "$GENEALOGIC_VERSION $GENEALOGIC_BUILD $GENEALOGIC_COMMIT $1"' sh "a b"
refuse "a build that fails" "" --env -- false
refuse "a command with no way to take the version" "needs --xcode or --env" -- echo built
refuse "nothing to run" "no command" --env --

commit two
expect "past a tag" "0.1.0 (2, HASH)"
refuse "a release past its tag" "HEAD is not 0.1.0" --release

git switch -q -c branch && commit three && commit four
on_branch="$(git rev-list --count HEAD)"
git switch -q main && git merge -q --no-ff -m "Merge branch" branch
expect "a merge counts above its branch ($on_branch)" "0.1.0 (5, HASH)"

git tag 1.1.0-beta.2 && git tag 1.1.0-beta.10
expect "the tenth beta is above the second" "1.1.0-beta.10 (5, HASH)" --release
expect "a beta, for xcodebuild" \
  "MARKETING_VERSION=1.1.0 CURRENT_PROJECT_VERSION=5 GENEALOGIC_VERSION=1.1.0-beta.10 GENEALOGIC_COMMIT=HASH" --xcode
git tag -a -m "Final" 1.1.0
expect "a final release above its betas" "1.1.0 (5, HASH)" --release

git switch -q --detach 0.1.0
expect "a later tag isn't behind HEAD" "0.1.0 (1, HASH)"
git switch -q main

refuse "an unknown option" "unknown option" --releese
command git clone -q --depth 1 "file://$tmp/repo" "$tmp/shallow"
cd "$tmp/shallow"
refuse "a shallow clone" "shallow"

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
echo "version.sh is right in every case."
