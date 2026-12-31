#!/usr/bin/env bash
#
# Say whether everything that changed between two commits is documentation no build or test
# reads (slice 103). CI skips the builds of a pull request when it is.
#
# Usage:
#   scripts/docs-only.sh <base> <head>      # exits 0 for docs only, 1 for anything else
#
# **When in doubt, build.** An error exits 1 too, and so does a change with no files in it.
# `README.md` isn't on the list: ReadmeExampleTests and url-dependency-test.sh read it.
#
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: scripts/docs-only.sh <base> <head>" >&2; exit 1; }

# `--no-renames`, or a file moved from the code into docs/ is listed only where it went.
files="$(git -c core.quotePath=true diff --no-renames --name-only "$1" "$2" --)" || exit 1
[ -n "$files" ] || { echo "Build: nothing changed."; exit 1; }

while IFS= read -r file; do
  case "$file" in
    docs/*|CLAUDE.md|CONTRIBUTING.md|SECURITY.md|TRADEMARKS.md) ;;
    # Git quotes a path with unusual characters, so one of those lands here as well.
    *) echo "Build: $file changed."; exit 1 ;;
  esac
done <<< "$files"
echo "Docs only."
