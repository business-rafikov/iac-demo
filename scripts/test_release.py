"""Tests scripts/release.py in a temporary repository, without network and AWS."""
import pathlib
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import release  # noqa: E402

REAL = release.ROOT
A, B, C = (f"sha256:{letter * 64}" for letter in "abc")


def git(*command):
    subprocess.run(["git", "-C", str(release.ROOT), "-c", "user.name=t", "-c", "user.email=t@example.com",
                    "-c", "commit.gpgsign=false", *command], check=True, capture_output=True)


def released(image, environment, version, purpose="service"):
    release.write(image, environment, purpose, version)
    git("add", "-A")
    git("commit", "-m", "release")


def refused(*arguments):
    try:
        release.choose(*arguments)
    except SystemExit as error:
        return str(error)
    raise AssertionError(f"was accepted: {arguments}")


# The lists in the workflow are the same as the files.
workflow = (REAL / ".github/workflows/release.yml").read_text()
lists = [set(item.split(", ")) for item in re.findall(r"options: \[(.*)\]", workflow)]
for name in release.PREVIOUS:
    assert set(release.load(name)["images"]) in lists, f"images of {name} differ from release.yml"
assert set(release.PREVIOUS) in lists

with tempfile.TemporaryDirectory() as folder:
    originals = {name: (REAL / release.path(name)).read_text() for name in release.PREVIOUS}
    release.ROOT = pathlib.Path(folder)
    zero = '{"images": {"crm": "sha256:%s", "logging": "sha256:%s"}}' % ("0" * 64, "0" * 64)
    for name in originals:
        file = release.ROOT / release.path(name)
        file.parent.mkdir(parents=True)
        file.write_text(zero)
    git("init", "-q")
    git("add", "-A")
    git("commit", "-m", "start")

    assert "Enter the version" in refused("crm", "development", "service")
    assert "Not a released version" in refused("crm", "development", "service", "latest")
    assert "Not a released version" in refused("crm", "development", "service", "sha256:" + "0" * 64)
    assert "in development first" in refused("crm", "testing", "service")
    assert release.choose("crm", "development", "service", A) == (A, "new")
    released("crm", "development", A)
    assert "already" in refused("crm", "development", "service", A)

    # No environment can be skipped.
    assert "in testing first" in refused("crm", "production-eu", "service")
    assert "testing does not have" in refused("crm", "production-eu", "service", A)
    assert release.choose("crm", "testing", "service") == (A, "new")
    released("crm", "testing", A)
    assert release.choose("crm", "production-eu", "service") == (A, "new")
    released("crm", "production-eu", A)

    # The next version, then the return to the one before.
    for name in ("development", "testing", "production-eu"):
        released("crm", name, B)
    assert release.choose("crm", "production-eu", "service", A) == (A, "return")
    assert "testing does not have" in refused("crm", "production-us", "service", A)
    assert "does not have" in refused("crm", "production-eu", "service", C)

    # A migration goes first and disappears with the release of the service.
    assert "no migration" in refused("logging", "development", "migration", A)
    released("crm", "development", C, "migration")
    content = release.load("development")
    assert content["images"]["crm"] == B and content["migration_images"] == {"crm": C}
    released("crm", "development", C)
    assert "migration_images" not in release.load("development")
    assert release.load("development")["images"]["logging"].endswith("0")
print("Order of releases is correct")
