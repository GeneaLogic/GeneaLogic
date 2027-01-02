#!/usr/bin/env bash
#
# Say whether a Swift package we depend on has a security advisory or a newer version, and
# update all three lockfiles together (slice 106). The vendored SQLite has its own script,
# update-sqlite.sh.
#
# Usage:
#   scripts/dependencies.sh --check         # exits 0 for nothing to do, 1 for something, 2 if
#                                           # it couldn't tell
#   scripts/dependencies.sh --update        # update the lockfiles, on a Mac
#   scripts/dependencies.sh --file-advisories | --file-versions
#                                           # file GitHub issues, for dependencies.yml
#
# `--update` stays within what the manifests allow. A new major version needs the manifests
# changed first: GeneaLogicKit/Package.swift and the root Package.swift together, or the CLI's
# manifest, or the app's Xcode project.
#
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

KIT=GeneaLogicKit/Package.resolved
CLI=GeneaLogicCLI/Package.resolved
APP=GeneaLogicApp/GeneaLogicApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

update() {
  command -v xcodebuild >/dev/null || { echo "--update needs a Mac with Xcode" >&2; exit 2; }

  # All three or none: a failure puts back what was there.
  saved="$(mktemp -d)"
  cp "$KIT" "$saved/kit"; cp "$CLI" "$saved/cli"; cp "$APP" "$saved/app"
  trap 'cp "$saved/kit" "$KIT"; cp "$saved/cli" "$CLI"; cp "$saved/app" "$APP"
        rm -rf "$saved"; echo "The lockfiles are as they were." >&2' EXIT

  swift package --package-path GeneaLogicKit update
  swift package --package-path GeneaLogicCLI update
  # xcodebuild has no "update". It picks the newest versions allowed when it has no lockfile
  # and a build folder it hasn't used: the usual one remembers the old versions.
  # `netrc` stops it asking for the keychain's github.com login (slice 105).
  rm "$APP"
  xcodebuild -resolvePackageDependencies \
    -project GeneaLogicApp/GeneaLogicApp.xcodeproj -scheme GeneaLogicApp \
    -derivedDataPath "$saved/build" \
    -packageAuthorizationProvider netrc
  [ -f "$APP" ] || { echo "xcodebuild wrote no lockfile" >&2; exit 2; }

  trap - EXIT
  rm -rf "$saved"
  echo
  git --no-pager diff --stat -- "$KIT" "$CLI" "$APP"
  echo "What is left, which needs the manifests changed:"
  python3 scripts/dependency-check.py --check || true
  echo
  echo "Now test both packages, on macOS and Linux, and the app."
}

case "${1:-}" in
  --check|--file-advisories|--file-versions) [ $# -eq 1 ] && exec python3 scripts/dependency-check.py "$1" ;;
  --update) [ $# -eq 1 ] && { update; exit; } ;;
esac
echo "usage: scripts/dependencies.sh --check | --update | --file-advisories | --file-versions" >&2
exit 2
