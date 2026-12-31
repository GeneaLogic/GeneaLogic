#!/usr/bin/env bash
#
# Check scripts/docs-only.sh in a throwaway repository (slice 103). CI runs it on Linux.
#
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/docs-only.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

git() {
  command git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"
}

# check <what> <what it says> <command that makes the change>: from `main`, on a branch
# merged as GitHub merges a pull request, so HEAD^1 and HEAD are what CI compares.
check() {
  local what="$1" expected="$2" status=0 actual; shift 2
  git switch -q -C pr main
  eval "$*"
  git add -A && git commit -q --allow-empty -m "$what"
  git switch -q --detach main && git merge -q --no-ff -m "Merge" pr
  actual="$("$SCRIPT" HEAD^1 HEAD 2>&1)" || status=$?
  if [ "$actual" != "$expected" ]; then
    echo "FAIL  $what: expected '$expected', got '$actual'"; failures=$((failures + 1))
  elif [ $((status == 0)) != $(( $([ "$expected" = "Docs only." ] && echo 1 || echo 0) )) ]; then
    echo "FAIL  $what: said '$actual' but exited $status"; failures=$((failures + 1))
  else echo "ok    $what"; fi
}

command git init -q -b main "$tmp/repo" && cd "$tmp/repo"
mkdir -p docs/slices src .github/workflows
seq 50 > src/notes.md
for file in docs/a.md docs/slices/1.md CLAUDE.md CONTRIBUTING.md SECURITY.md TRADEMARKS.md \
  README.md src/a.swift src/README.md .github/workflows/ci.yml; do echo one > "$file"; done
git add -A && git commit -q -m one

check "docs" "Docs only." "echo two > docs/a.md; echo new > docs/slices/2.md"
check "each file on the list" "Docs only." \
  'for f in CLAUDE CONTRIBUTING SECURITY TRADEMARKS; do echo two > $f.md; done'
check "a doc deleted" "Docs only." "git rm -q docs/a.md"
check "a doc moved within docs" "Docs only." "git mv docs/a.md docs/slices/a.md"
check "code" "Build: src/a.swift changed." "echo two > src/a.swift"
check "code and docs" "Build: src/a.swift changed." "echo two > docs/a.md; echo two > src/a.swift"
check "the README" "Build: README.md changed." "echo two > README.md"
check "Markdown among the code" "Build: src/README.md changed." "echo two > src/README.md"
check "the workflow" "Build: .github/workflows/ci.yml changed." "echo two > .github/workflows/ci.yml"
check "a file moved from the code into docs" "Build: src/notes.md changed." \
  "git mv src/notes.md docs/notes.md"
check "a file moved from docs into the code" "Build: src/moved.md changed." \
  "git mv docs/a.md src/moved.md"
check "code deleted" "Build: src/a.swift changed." "git rm -q src/a.swift"
check "a path that only starts like docs" "Build: docs.swift changed." "echo new > docs.swift"
check "an accented name" 'Build: "docs/\303\251.md" changed.' "echo new > docs/é.md"
check "no changes" "Build: nothing changed." true

# What main gained since the branch was cut isn't the pull request's.
git switch -q -C pr main && echo two > docs/a.md && git commit -qam docs
git switch -q -C later main && echo two > src/a.swift && git commit -qam code
git merge -q --no-ff -m Merge pr
if [ "$("$SCRIPT" HEAD^1 HEAD)" = "Docs only." ]; then echo "ok    main moved on"; else
  echo "FAIL  main moved on"; failures=$((failures + 1)); fi

for arguments in "" "HEAD" "HEAD^1 no-such-commit"; do
  # shellcheck disable=SC2086
  if "$SCRIPT" $arguments > /dev/null 2>&1; then
    echo "FAIL  bad arguments '$arguments' passed"; failures=$((failures + 1))
  else echo "ok    bad arguments '$arguments'"; fi
done

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
echo "docs-only.sh is right in every case."
