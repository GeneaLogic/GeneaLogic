"""The checking half of scripts/dependencies.sh, which says how to run it.

It reads every checked-in Package.resolved, so a new dependency is covered without a list. For
each package it asks the project itself, on GitHub, for its tags and its published advisories.
GitHub's own alerts read a database that lists only some of those (slice 106).

**If it can't tell, it fails**, after it has dealt with the projects it could read. It never
reports "nothing found" for the others.
"""

import json
import os
import re
import subprocess
import sys
import tempfile

ADVISORY_LABEL = "dependency-advisory"
UPDATE_LABEL = "dependency-update"
# A pre-release starts with a letter here, so "5.1.2-5.2.0" isn't taken for one.
VERSION = re.compile(r"(?<![\w.-])v?(\d+(?:\.\d+)+)(?:-([A-Za-z](?:[0-9A-Za-z.-]*[0-9A-Za-z])?))?")


class CannotTell(Exception):
    pass


FAILURES = (CannotTell, OSError, ValueError, KeyError, TypeError, AttributeError)


def report(error, subject="the dependencies"):
    reason = error if isinstance(error, CannotTell) else repr(error)
    print(f"Couldn't check {subject}: {reason}", file=sys.stderr)


def each_project(action):
    """Runs `action` for every project, and returns the ones it failed for."""
    failed = []
    for repository, ours in pins().items():
        try:
            action(repository, ours)
        except FAILURES as error:
            report(error, repository)
            failed.append(repository)
    return failed


def run(*command, stdin=None):
    done = subprocess.run(command, input=stdin, capture_output=True, text=True)
    if done.returncode != 0:
        raise CannotTell(f"{' '.join(command[:3])} failed: {done.stderr.strip()}")
    return done.stdout


def order(version):
    """A key that sorts versions as SemVer does: a pre-release comes before its release."""
    numbers, prerelease = VERSION.fullmatch(version).groups()
    numbers = [int(n) for n in numbers.split(".")]
    while numbers and numbers[-1] == 0:
        numbers.pop()
    if prerelease is None:
        return (numbers, 1, [])
    parts = [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in prerelease.split(".")]
    return (numbers, 0, parts)


def major(version):
    return VERSION.fullmatch(version).group(1).split(".")[0]


def pins():
    """Each package's GitHub repository, and the lowest version any lockfile has."""
    lockfiles = run("git", "ls-files", "*Package.resolved").splitlines()
    found = {}
    for path in lockfiles:
        with open(path) as file:
            for pin in json.load(file)["pins"]:
                name, location = pin["identity"], pin["location"]
                version = pin["state"].get("version")
                repository = re.fullmatch(
                    r"https://github\.com/([\w.-]+/[\w.-]+?)(?:\.git)?/?", location)
                if not repository:
                    raise CannotTell(f"{name} isn't on GitHub: {location}")
                if not version or not VERSION.fullmatch(version):
                    raise CannotTell(f"{name} isn't pinned to a version in {path}")
                repository = repository.group(1)
                if repository not in found or order(version) < order(found[repository]):
                    found[repository] = version
    if not found:
        raise CannotTell("no lockfile has a package in it")
    return dict(sorted(found.items(), key=lambda item: item[0].lower()))


def published_advisories(repository):
    token = os.environ.get("GH_TOKEN")
    # On standard input, so the token isn't in the process list.
    config = f'header = "Authorization: Bearer {token}"\n' if token else ""
    url = f"https://api.github.com/repos/{repository}/security-advisories?per_page=100"
    found = []
    while url:
        with tempfile.NamedTemporaryFile("r") as headers:
            page = json.loads(run(
                "curl", "-fsSL", "--max-time", "60", "--retry", "2", "--config", "-",
                "-D", headers.name, url, stdin=config))
            following = re.search(
                r'^link:.*<(https://api\.github\.com/[^>]+)>;\s*rel="next"', headers.read(),
                re.IGNORECASE | re.MULTILINE)
        if not isinstance(page, list):
            raise CannotTell(f"{repository}'s advisories aren't a list")
        found += page
        url = following.group(1) if following else None
    return found


def advisories(repository, ours):
    """The ones our version isn't known to be clear of.

    The affected ranges are free text ("All", "4.0.0 - 4.3.0"), so they aren't read. We are
    clear at or above every version named as fixed. We are not clear if none is named, or if
    the text has a number left over that we couldn't read as a version ("1.9.6 and 3.x").
    """
    for advisory in published_advisories(repository):
        if advisory.get("withdrawn_at"):
            continue
        ghsa = advisory["ghsa_id"]
        if not re.fullmatch(r"GHSA(-[0-9a-z]{4}){3}", ghsa):
            raise CannotTell(f"{repository} has an advisory with an odd ID")
        fixed, readable = [], True
        for package in advisory.get("vulnerabilities") or [{}]:
            text = package.get("patched_versions") or ""
            named = [match.group(0) for match in VERSION.finditer(text)]
            readable = readable and bool(named) and not re.search(r"\d", VERSION.sub("", text))
            fixed += named
        if readable and all(order(ours) >= order(version) for version in fixed):
            continue
        severity = advisory.get("severity")
        yield {
            "id": ghsa,
            "severity": severity if severity in ("low", "medium", "high", "critical") else "unrated",
            "fixed": sorted(set(fixed), key=order) if readable else [],
            "url": f"https://github.com/{repository}/security/advisories/{ghsa}",
        }


def newer(repository, ours):
    """The newest version our manifests allow, and the newest of all, where above ours.

    The highest final tag, not the latest release: a fix to an older version can come out last.
    """
    listing = run("git", "ls-remote", "--tags", "--refs", f"https://github.com/{repository}")
    tags = [line.rpartition("refs/tags/")[2] for line in listing.splitlines()]
    tags = [tag for tag in tags if (m := VERSION.fullmatch(tag)) and m.group(2) is None]
    if not tags:
        raise CannotTell(f"{repository} has no version tags")
    newest = max(tags, key=order)
    allowed = max((t for t in tags if major(t) == major(ours)), key=order, default=ours)
    return (allowed if order(allowed) > order(ours) else None,
            newest if order(newest) > order(ours) and major(newest) != major(ours) else None)


def describe_newer(repository, ours, allowed, new_major):
    parts = []
    if allowed:
        parts.append(f"{allowed} is out")
    if new_major:
        parts.append(f"{new_major} is a new major version, which needs the manifests changed")
    return f"{repository} {ours}: {'; '.join(parts)}"


def describe_fix(advisory):
    return f"fixed in {', '.join(advisory['fixed'])}" if advisory["fixed"] else "no clear fix named"


def check():
    found = []

    def look(repository, ours):
        before = len(found)
        for advisory in advisories(repository, ours):
            found.append(f"{repository} {ours}: {advisory['severity']} advisory, "
                         f"{describe_fix(advisory)}: {advisory['url']}")
            print(found[-1])
        allowed, new_major = newer(repository, ours)
        if allowed or new_major:
            found.append(describe_newer(repository, ours, allowed, new_major))
            print(found[-1])
        if len(found) == before:
            print(f"{repository} {ours}: current, no advisories")

    return 2 if each_project(look) else 1 if found else 0


def file_issue(title, body, label):
    # Against the earliest open version, as sqlite-freshness.yml does.
    titles = json.loads(run(
        "gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/milestones?state=open&per_page=100"))
    versions = sorted((m["title"] for m in titles if VERSION.fullmatch(m["title"])), key=order)
    milestone = ["--milestone", versions[0]] if versions else []
    print(run("gh", "issue", "create", "--title", title, "--body", body, "--label", label,
              *milestone).strip())


def issues(label, description, state):
    # `--force` makes this succeed when the label is there already.
    run("gh", "label", "create", label, "--color", "ededed", "--description", description, "--force")
    return json.loads(run("gh", "issue", "list", "--label", label, "--state", state,
                          "--limit", "1000", "--json", "number,title,state"))


def file_advisories():
    """One issue for each, once. Closing it says the advisory is dealt with.

    It is filed again if the fix it names changes, since a first fix can turn out incomplete.
    An issue that is still open is updated instead. The title carries the ID and the fix.

    Only an issue with our label counts as filed, since anyone can open one but not label it.
    """
    filed = issues(ADVISORY_LABEL, "A dependency has a security advisory", "all")

    def file(repository, ours):
        for advisory in advisories(repository, ours):
            key = f"({advisory['id']}, {describe_fix(advisory)})"
            if any(key in issue["title"] for issue in filed):
                print(f"{advisory['id']} is filed already.")
                continue
            name = repository.split("/")[1]
            title = f"{name} {ours} has a {advisory['severity']} security advisory {key}"
            body = (
                f"[{advisory['id']}]({advisory['url']}) may cover **{name} {ours}**, the version we "
                f"use: {describe_fix(advisory)}.\n\n"
                "If it affects us, run `scripts/dependencies.sh --update` on a Mac. A new major "
                "version needs the manifests changed first. If it doesn't, close this and say why: "
                "it is filed again only if the version that fixes it changes.\n\n"
                "_Filed automatically by the Dependencies workflow._")
            still_open = [issue["number"] for issue in filed
                          if advisory["id"] in issue["title"] and issue["state"] == "OPEN"]
            if still_open:
                run("gh", "issue", "edit", str(still_open[0]), "--title", title, "--body", body)
                print(f"Updated issue {still_open[0]}: {advisory['id']} names a different fix.")
            else:
                file_issue(title, body, ADVISORY_LABEL)

    return 2 if each_project(file) else 0


def file_versions():
    lines = []

    def look(repository, ours):
        allowed, new_major = newer(repository, ours)
        if allowed or new_major:
            lines.append("- " + describe_newer(repository, ours, allowed, new_major))

    failed = each_project(look)
    if not lines:
        print("Nothing newer was found.")
        return 2 if failed else 0
    lines += [f"- {repository}: couldn't be checked" for repository in failed]
    title = "Swift dependencies are behind"
    body = ("\n".join(lines) + "\n\nRun `scripts/dependencies.sh --update` on a Mac, which updates "
            "all three lockfiles, then test both packages and the app.\n\n"
            "_Filed automatically by the Dependencies workflow._")
    existing = issues(UPDATE_LABEL, "Swift packages need updating", "open")
    if existing:
        # Leave its milestone alone: one set at triage is a decision.
        run("gh", "issue", "edit", str(existing[0]["number"]), "--title", title, "--body", body)
        print(f"Refreshed issue {existing[0]['number']}.")
    else:
        file_issue(title, body, UPDATE_LABEL)
    return 2 if failed else 0


if __name__ == "__main__":
    action = {"--check": check, "--file-advisories": file_advisories,
              "--file-versions": file_versions}[sys.argv[1]]
    try:
        sys.exit(action())
    except FAILURES as error:
        report(error)
        sys.exit(2)
