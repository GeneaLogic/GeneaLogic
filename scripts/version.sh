#!/usr/bin/env bash
#
# Say which version HEAD is, from its git tags (slice 102). A build is stamped by passing
# this script's values to it; a build that doesn't go through here calls itself a
# development build.
#
# Usage:
#   scripts/version.sh                      # 0.1.0 (236, 183b864)
#   scripts/version.sh --xcode -- xcodebuild … build
#   scripts/version.sh --env -- swift build --package-path GeneaLogicCLI
#   scripts/version.sh --release …          # refuses unless HEAD is exactly what a tag says
#
# After `--` comes the build, which this runs with the values. Without it, the values are
# printed. Don't write `xcodebuild … $(scripts/version.sh --xcode)`: the shell ignores a
# failure in there, so a build that was refused goes ahead without a version.
#
# - The version is the highest tag HEAD contains: `0.1.0`, or `1.1.0-beta.1`, no `v`. A
#   final release is higher than its betas. With no tag yet it is 0.0.0.
# - The build number is the full count of HEAD's commits. Not `--first-parent`: that counts
#   a branch's commits one by one and its merge as one, so it falls when a branch lands.
# - Uncommitted changes, untracked files included, mark the commit `-modified`.
#
set -euo pipefail

fail() { echo "version.sh: $*" >&2; exit 1; }

format=line
release=false
runs_build=false
while [ $# -gt 0 ]; do
  case "$1" in
    --xcode) format=xcode ;;
    --env) format=env ;;
    --release) release=true ;;
    --) shift; runs_build=true; break ;;
    *) fail "unknown option $1 (see the top of the script)" ;;
  esac
  shift
done
if $runs_build; then
  [ $# -gt 0 ] || fail "there is no command after --"
  [ "$format" != line ] || fail "a command needs --xcode or --env, to say how it takes the version"
fi

# The build runs where the caller is, so only git is pointed at the repository.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
git() { command git -C "$root" "$@"; }

shallow="$(git rev-parse --is-shallow-repository)" || fail "the version comes from git, and this is not a clone"
[ "$shallow" = false ] \
  || fail "this clone is shallow, so its commits can't be counted (git fetch --unshallow --tags)"

# `versionsort.suffix` is what sorts 1.1.0-beta.1 below 1.1.0.
tag="$(git -c versionsort.suffix=- tag --merged HEAD --sort=-version:refname \
  | awk '/^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$/ && !found { print; found = 1 }')"
version="${tag:-0.0.0}"
build="$(git rev-list --count HEAD)"
commit="$(git rev-parse --short=7 HEAD)"
# Said outright, because the user's `status.showUntrackedFiles` can hide them.
modified="$(git status --porcelain --untracked-files=normal)"
[ -z "$modified" ] || commit="$commit-modified"

if $release; then
  [ -n "$tag" ] || fail "a release needs a tag, and HEAD has none behind it"
  [ "$(git rev-parse "$tag^{commit}")" = "$(git rev-parse HEAD)" ] \
    || fail "a release is built from its tag, and HEAD is not $tag"
  [ -z "$modified" ] || fail "a release has no uncommitted changes, and this has some"
fi

case "$format" in
  line)
    echo "$version ($build, $commit)"
    exit
    ;;
  # Apple wants numbers only in the app's version, so a beta is told apart by its build
  # number, and the whole version goes in a key of our own.
  xcode)
    values=("MARKETING_VERSION=${version%%-*}" "CURRENT_PROJECT_VERSION=$build"
      "GENEALOGIC_VERSION=$version" "GENEALOGIC_COMMIT=$commit")
    ;;
  env)
    values=("GENEALOGIC_VERSION=$version" "GENEALOGIC_BUILD=$build"
      "GENEALOGIC_COMMIT=$commit")
    ;;
esac

if ! $runs_build; then
  printf '%s\n' "${values[@]}"
elif [ "$format" = xcode ]; then
  exec "$@" "${values[@]}"
else
  exec env "${values[@]}" "$@"
fi
