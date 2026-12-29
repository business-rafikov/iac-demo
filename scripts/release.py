#!/usr/bin/env python3
"""Versions of images in config/environments/<environment>/releases.tfvars.json. Used by the workflow Release.

  release.py choose <image> <environment> <purpose> [version]   checks the order, prints the version
  release.py write  <image> <environment> <purpose> <version>   writes it into the file

purpose: service, or migration for the change of a database before the service.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Where a version has to be before it may go to the environment.
PREVIOUS = {"development": None, "testing": "development",
            "production-eu": "testing", "production-us": "testing", "production-au": "testing"}
MIGRATIONS = ("crm", "wordpress", "evaluation")


def path(environment):
    return f"config/environments/{environment}/releases.tfvars.json"


def load(environment):
    return json.loads((ROOT / path(environment)).read_text())


def is_real(version):
    return bool(re.fullmatch(r"sha256:[0-9a-f]{64}", version)) and set(version[7:]) != {"0"}


def used_before(image, environment):
    """All versions that this environment has had, from the history of Git."""
    def git(*command):
        return subprocess.run(["git", "-C", str(ROOT), *command], check=True, capture_output=True, text=True).stdout
    versions = set()
    for commit in git("log", "--diff-filter=AM", "--format=%H", "--", path(environment)).split():
        versions.add(json.loads(git("show", f"{commit}:{path(environment)}"))["images"].get(image))
    return versions


def choose(image, environment, purpose, version=""):
    """Returns the version and whether it is new here or a return to an earlier one."""
    if environment not in PREVIOUS:
        sys.exit(f"Unknown environment: {environment}")
    current = load(environment)
    if image not in current["images"]:
        sys.exit(f"Unknown image: {image}")
    if purpose == "migration" and image not in MIGRATIONS:
        sys.exit(f"{image} has no migration, only: {', '.join(MIGRATIONS)}")
    previous = PREVIOUS[environment]
    offered = load(previous)["images"][image] if previous else version
    version = version or offered
    if not version:
        sys.exit("Enter the version: the workflow of the application prints it (sha256:...)")
    if not is_real(version):
        sys.exit(f"Not a released version: {version}" + (f". Release {image} in {previous} first" if version == offered and previous else ""))
    key = "migration_images" if purpose == "migration" else "images"
    if current.get(key, {}).get(image) == version:
        sys.exit(f"{environment} already has this version of {image}")
    if version in used_before(image, environment):
        return version, "return"
    if version != offered:
        sys.exit(f"{previous} does not have this version. Release it there first, or choose one that {environment} had before")
    return version, "new"


def write(image, environment, purpose, version):
    if not is_real(version):
        sys.exit(f"Not a released version: {version}")
    content = load(environment)
    migrations = content.pop("migration_images", {})
    if purpose == "migration":
        migrations[image] = version
    else:
        content["images"][image] = version
        # From now on the migration uses the version of the service again.
        migrations.pop(image, None)
    if migrations:
        content["migration_images"] = migrations
    (ROOT / path(environment)).write_text(json.dumps(content, indent=2) + "\n")


if __name__ == "__main__":
    if len(sys.argv) < 5 or sys.argv[1] not in ("choose", "write") or sys.argv[4] not in ("service", "migration"):
        sys.exit(__doc__)
    if sys.argv[1] == "choose":
        chosen, kind = choose(*sys.argv[2:6])
        print(f"version={chosen}\nkind={kind}")
    else:
        write(*sys.argv[2:6])
