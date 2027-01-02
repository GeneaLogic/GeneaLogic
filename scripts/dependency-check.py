"""The checking half of scripts/dependencies.sh, which says how to run it.

It reads every checked-in Package.resolved, so a new dependency is covered without a list. For
each package it asks the project itself, on GitHub, for its tags and its published advisories.
GitHub's own alerts read a database that lists only some of those (slice 106).

**If it can't tell, it fails.** It never reports "nothing found" for a project it couldn't read.
"""

import json
import os
import re
import subprocess
import sys
import tempfile

ADVISORY_LABEL = "dependency-advisory"
UPDATE_LABEL = "dependency-update"
VERSION = re.compile(r"(?<![\w.-])v?(\d+(?:\.\d+)+)(?:-([0-9A-Za-z.-]*[0-9A-Za-z]))?")


class CannotTell(Exception):
    pass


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
    clear at or above every version named as fixed, and not clear if none is named.
    """
    for advisory in published_advisories(repository):
        if advisory.get("withdrawn_at"):
            continue
        ghsa = advisory["ghsa_id"]
        if not re.fullmatch(r"GHSA(-[0-9a-z]{4}){3}", ghsa):
            raise CannotTell(f"{repository} has an advisory with an odd ID")
        fixed, all_named = [], True
        for package in advisory.get("vulnerabilities") or [{}]:
            named = [m.group(0) for m in VERSION.finditer(package.get("patched_versions") or "")]
            all_named = all_named and bool(named)
            fixed += named
        if all_named and all(order(ours) >= order(version) for version in fixed):
            continue
        severity = advisory.get("severity")
        yield {
            "id": ghsa,
            "severity": severity if severity in ("low", "medium", "high", "critical") else "unrated",
            "fixed": sorted(set(fixed), key=order),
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
    return f"fixed in {', '.join(advisory['fixed'])}" if advisory["fixed"] else "no fix named"


def check():
    something = False
    for repository, ours in pins().items():
        lines = [f"{repository} {ours}: {a['severity']} advisory, {describe_fix(a)}: {a['url']}"
                 for a in advisories(repository, ours)]
        allowed, new_major = newer(repository, ours)
        if allowed or new_major:
            lines.append(describe_newer(repository, ours, allowed, new_major))
        something = something or bool(lines)
        print("\n".join(lines) or f"{repository} {ours}: current, no advisories")
    return 1 if something else 0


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
                          "--limit", "1000", "--json", "number,title"))


def file_advisories():
    """One issue for each, once. Closing it says the advisory doesn't affect us.

    Only an issue with our label counts as filed, since anyone can open one but not label it.
    """
    filed = " ".join(i["title"] for i in issues(
        ADVISORY_LABEL, "A dependency has a security advisory", "all"))
    for repository, ours in pins().items():
        for advisory in advisories(repository, ours):
            if advisory["id"] in filed:
                print(f"{advisory['id']} is filed already.")
                continue
            name = repository.split("/")[1]
            file_issue(
                f"{name} {ours} has a {advisory['severity']} security advisory ({advisory['id']})",
                f"[{advisory['id']}]({advisory['url']}) may cover **{name} {ours}**, the version we "
                f"use: {describe_fix(advisory)}.\n\n"
                "If it affects us, run `scripts/dependencies.sh --update` on a Mac. A new major "
                "version needs the manifests changed first. If it doesn't, close this and say why: "
                "it won't be filed again.\n\n"
                "_Filed automatically by the Dependencies workflow._",
                ADVISORY_LABEL)
    return 0


def file_versions():
    lines = []
    for repository, ours in pins().items():
        allowed, new_major = newer(repository, ours)
        if allowed or new_major:
            lines.append("- " + describe_newer(repository, ours, allowed, new_major))
    if not lines:
        print("Every dependency is current.")
        return 0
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
    return 0


if __name__ == "__main__":
    action = {"--check": check, "--file-advisories": file_advisories,
              "--file-versions": file_versions}[sys.argv[1]]
    try:
        sys.exit(action())
    except (CannotTell, OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"Couldn't check the dependencies: {error!r}" if not isinstance(error, CannotTell)
              else f"Couldn't check the dependencies: {error}", file=sys.stderr)
        sys.exit(2)
