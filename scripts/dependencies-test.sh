#!/usr/bin/env bash
#
# Check scripts/dependencies.sh against made-up projects (slice 106), with stand-ins for curl,
# gh and `git ls-remote`, so nothing reaches the network. CI runs it on macOS.
#
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

mkdir -p "$tmp/repo/scripts" "$tmp/bin" "$tmp/web"
cp "$SCRIPTS/dependencies.sh" "$SCRIPTS/dependency-check.py" "$tmp/repo/scripts/"
export WEB="$tmp/web" REAL_GIT; REAL_GIT="$(command -v git)"
export PATH="$tmp/bin:$PATH" GITHUB_REPOSITORY=our/app
unset GH_TOKEN

# A project's advisories are in $WEB/<owner>-<name>.json (and .2.json for a second page), its
# tags in .tags. A missing file is a project that can't be read.
cat > "$tmp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case "$1" in -D) headers="$2"; shift ;; https://*) url="$1" ;; esac; shift; done
cat > /dev/null
name="${url#https://api.github.com/repos/}"; name="${name%%/security-advisories*}"; name="${name/\//-}"
case "$url" in *page=2*) exec cat "$WEB/$name.2.json" ;; esac
[ ! -e "$WEB/$name.2.json" ] || echo "link: <${url}&page=2>; rel=\"next\"" > "$headers"
exec cat "$WEB/$name.json"
FAKE
cat > "$tmp/bin/git" <<'FAKE'
#!/usr/bin/env bash
[ "$1" = ls-remote ] || exec "$REAL_GIT" "$@"
name="${4#https://github.com/}"
sed 's#^#0000 refs/tags/#' "$WEB/${name/\//-}.tags"
FAKE
cat > "$tmp/bin/gh" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "issue list") cat "$WEB/issues.json" ;;
  "api "*) echo '[{"title": "1.0"}, {"title": "0.10"}, {"title": "0.9"}, {"title": "Someday"}]' ;;
  "issue create"|"issue edit") printf '%s\n' "$*" >> "$WEB/filed" ;;
esac
FAKE
chmod +x "$tmp/bin/"*

cd "$tmp/repo"
"$REAL_GIT" init -q -b main .

# pin <lockfile> <package@version>…
pin() {
  local file="$1" pins="" package; shift; mkdir -p "$(dirname "$file")"
  for package in "$@"; do
    pins="$pins${pins:+,}{\"identity\": \"${package%@*}\", \"state\": {\"version\": \"${package#*@}\"},
      \"location\": \"https://github.com/${OWNER:-some}/${package%@*}.git\"}"
  done
  echo "{\"pins\": [$pins]}" > "$file"; "$REAL_GIT" add -A
}
# advisory <id's last four> <affected> <fixed, or null>
advisory() {
  local fixed=null; [ "$3" = null ] || fixed="\"$3\""
  echo "{\"ghsa_id\": \"GHSA-aaaa-bbbb-$1\", \"severity\": \"high\", \"withdrawn_at\": null,
    \"vulnerabilities\": [{\"vulnerable_version_range\": \"$2\", \"patched_versions\": $fixed}]}"
}
list() { local IFS=,; echo "[$*]"; }
# project <name> <tags> [advisory…]
project() {
  local name="$1" tags="$2"; shift 2
  printf '%s\n' $tags > "$WEB/some-$name.tags"; list "$@" > "$WEB/some-$name.json"
}
# expect <what> <exit code> <words it says, or "!words" it mustn't>…, after `try <option>`
try() { output="$(scripts/dependencies.sh "$1" 2>&1)" && code=0 || code=$?; }
expect() {
  local what="$1" wanted="$2" words bad=""; shift 2
  [ "$code" = "$wanted" ] || bad="exit $code, not $wanted"
  for words in "$@"; do case "$words" in
    !*) [[ "$output" != *"${words#!}"* ]] || bad="$bad; it says '${words#!}'" ;;
    *) [[ "$output" == *"$words"* ]] || bad="$bad; it doesn't say '$words'" ;;
  esac; done
  if [ -z "$bad" ]; then echo "ok    $what"; else
    echo "FAIL  $what: $bad"; printf '%s\n' "$output" | sed 's/^/        /'; failures=$((failures + 1)); fi
}

pin Package.resolved lib@2.11.2

project lib "2.11.2 2.11.0 notes-3.0 3.0.0-beta.1" \
  "$(advisory 0001 '<= 2.11.1' 2.11.2)" "$(advisory 0002 All '2.11 (and follow mitigations section)')" \
  "$(advisory 0003 '<= 2.10.1' 2.11.0-beta.2)" "$(advisory 0004 '4.0.0 - 4.3.0' '2.9.6, 2.10')"
try --check; expect "current" 0 "current, no advisories" '!GHSA'

project lib "2.11.2 v2.12.0 2.12.1 2.9.9"
try --check; expect "a newer version" 1 "2.12.1 is out" '!major'
project lib "2.11.2 2.11.10 2.11.9 10.0.0 9.1.0"
try --check; expect "a new major version as well" 1 "2.11.10 is out" "10.0.0 is a new major version"
project lib "2.11.2 1.9.0"
try --check; expect "an older version released later" 0 "current"

project lib 2.11.2 "$(advisory 0001 '<= 2.11.2' 2.11.3)"
try --check; expect "an advisory" 1 "high advisory, fixed in 2.11.3" \
  "https://github.com/some/lib/security/advisories/GHSA-aaaa-bbbb-0001"
project lib 2.11.2 "$(advisory 0001 All null)"
try --check; expect "one with no fix" 1 "no clear fix named"
project lib 2.11.2 "$(advisory 0001 All 'see section 4')"
try --check; expect "one whose fix is only words" 1 "no clear fix named"
project lib 2.11.2 '{"ghsa_id": "GHSA-aaaa-bbbb-0001", "severity": null, "vulnerabilities": []}'
try --check; expect "one that names nothing" 1 "unrated advisory"
project lib 2.11.2 "$(advisory 0001 All '2.9.6, 2.12.0')"
try --check; expect "one fixed in an older version and a newer" 1 "GHSA"
for fixed in '1.9.6, 3' '1.9.6 and 3.x' '1.9.6, lib-2.12.0' '2.11.1-2.12.0'; do
  project lib 2.11.2 "$(advisory 0001 All "$fixed")"
  try --check; expect "one whose fix is partly unreadable: $fixed" 1 "no clear fix named"
done
project lib 2.11.2 "$(advisory 0001 All 9.9 | sed 's/null/"2026-01-01"/')"
try --check; expect "a withdrawn one" 0 '!GHSA'
project lib 2.11.2; list "$(advisory 0009 All 9.9)" > "$WEB/some-lib.2.json"
try --check; expect "one on the second page" 1 GHSA-aaaa-bbbb-0009
rm "$WEB/some-lib.2.json"

pin Package.resolved lib@2.11.0-beta.2
project lib 2.11.0 "$(advisory 0001 All 2.11.0)"
try --check; expect "a pre-release isn't its release" 1 "fixed in 2.11.0" "2.11.0 is out"
pin Package.resolved lib@2.11.2; pin app/Package.resolved lib@2.11.1
project lib 2.11.2
try --check; expect "the lowest version any lockfile has" 1 "lib 2.11.1: 2.11.2 is out"
rm -r app; "$REAL_GIT" add -A

# The case this is for: swift-crypto's advisories as of 2027-01-02. 8q93, jwv7 and rch3 cover
# 3.15.1. The other two begin at 4.0.0, and are reported because ranges aren't read.
OWNER=apple pin Package.resolved swift-crypto@3.15.1
printf '%s\n' 3.15.1 4.5.1 5.4.0 > "$WEB/apple-swift-crypto.tags"
list "$(advisory c24m '>= 4.0.0, <= 5.1.1' 5.1.2)" "$(advisory jwv7 '>= 3.10.0, <= 5.0.2' 5.0.3)" \
  "$(advisory rch3 '<=5.1.1' 5.1.2)" "$(advisory 8q93 '>= 3.2.0, <= 4.5.0' 4.5.1)" \
  "$(advisory 9m44 '4.0.0 - 4.3.0' 4.3.1)" > "$WEB/apple-swift-crypto.json"
try --check; expect "the three that were missed" 1 jwv7 rch3 8q93 "5.4.0 is a new major version"
OWNER=apple pin Package.resolved swift-crypto@5.4.0
try --check; expect "and none after the update" 0 '!GHSA'

# What it can't read must never look like good news.
pin Package.resolved lib@2.11.2
project lib 2.11.2; rm "$WEB/some-lib.json"
try --check; expect "advisories that can't be read" 2 "Couldn't check"
echo '{"message": "Not Found"}' > "$WEB/some-lib.json"
try --check; expect "advisories that aren't a list" 2 "Couldn't check"
project lib 2.11.2; rm "$WEB/some-lib.tags"
try --check; expect "tags that can't be read" 2 "Couldn't check"
project lib "nightly"
try --check; expect "no version tags" 2 "Couldn't check"
echo '{"pins": [{"identity": "lib", "location": "https://github.com/some/lib",
  "state": {"branch": "main"}}]}' > Package.resolved
try --check; expect "a package with no version" 2 "isn't pinned to a version"
echo '{"pins": [{"identity": "lib", "location": "https://example.org/lib",
  "state": {"version": "1.0"}}]}' > Package.resolved
try --check; expect "a package that isn't on GitHub" 2 "isn't on GitHub"
echo '{"pins": []}' > Package.resolved
try --check; expect "no packages at all" 2 "no lockfile"

# One project that can't be read doesn't hide the others, or its own advisories.
pin Package.resolved bad@1.0 lib@2.11.2 worse@1.0
project bad 1.0; rm "$WEB/some-bad.json"
project lib 2.11.2 "$(advisory 0001 All 2.12.0)"
project worse 1.0 "$(advisory 0002 All 1.1)"; rm "$WEB/some-worse.tags"
try --check; expect "the other projects are still checked" 2 "check some/bad" 0001 0002 "check some/worse"

# Filing. `expect` reads what gh was asked to do.
file() { rm -f "$WEB/filed"; try "$1"; output="$output $(cat "$WEB/filed" 2>/dev/null || true)"; }
echo '[]' > "$WEB/issues.json"
file --file-advisories; expect "and still filed" 2 "(GHSA-aaaa-bbbb-0001, fixed in 2.12.0)" "(GHSA-aaaa-bbbb-0002, fixed in 1.1)"
project lib "2.11.2 2.12.0"
file --file-versions; expect "versions too, saying what is missing" 2 "2.12.0 is out" "some/worse: couldn't be checked"
pin Package.resolved lib@2.11.2
project lib "2.11.2 2.12.0" "$(advisory 0001 All 2.12.0)" "$(advisory 0002 All null)"
# filed <state> <fix>: issue 7 is for the first advisory.
filed() {
  echo "[{\"number\": 7, \"state\": \"$1\",
    \"title\": \"lib 2.11.1 has a high security advisory (GHSA-aaaa-bbbb-0001, $2)\"}]" > "$WEB/issues.json"
}
filed CLOSED "fixed in 2.12.0"
file --file-advisories
expect "an advisory is filed once, in the earliest milestone" 0 "0001 is filed already" \
  "issue create --title lib 2.11.2 has a high security advisory (GHSA-aaaa-bbbb-0002, no clear fix named)" \
  "--label dependency-advisory --milestone 0.9"
for fix in "fixed in 2.11.2" "fixed in 2.12" "no clear fix named"; do
  filed CLOSED "$fix"; file --file-advisories
  expect "and again when its fix changes from '$fix'" 0 "bbbb-0001, fixed in 2.12.0)" '!0001 is filed already' '!issue edit'
done
filed OPEN "fixed in 2.11.2"; file --file-advisories
expect "but an open issue is updated instead" 0 "issue edit 7 --title lib 2.11.2" "bbbb-0001, fixed in 2.12.0)" \
  '!issue create --title lib 2.11.2 has a high security advisory (GHSA-aaaa-bbbb-0001'
file --file-versions; expect "the versions issue is refreshed" 0 "issue edit 7" "2.12.0 is out" '!issue create'
echo '[]' > "$WEB/issues.json"
file --file-versions; expect "or filed" 0 "issue create" "--label dependency-update --milestone 0.9"
project lib 2.11.2
file --file-versions; expect "or not needed" 0 "Nothing newer" '!issue create'
rm "$WEB/issues.json"; project lib 2.11.2 "$(advisory 0001 All null)"
file --file-advisories; expect "nothing is filed if the issues can't be read" 2 '!issue create'

[ "$failures" -eq 0 ] || { echo "$failures failed"; exit 1; }
