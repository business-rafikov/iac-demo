"""Tests scripts/locations.py with a copy of config/, without network and AWS."""
import contextlib
import io
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import locations  # noqa: E402

REAL = locations.ROOT


def run(*arguments):
    output = io.StringIO()
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
        try:
            code = locations.main(list(arguments))
        except SystemExit as error:
            code = 2
            print(error)
    return code, output.getvalue()


def files():
    return {file: file.read_bytes() for file in (locations.ROOT / "config").rglob("*") if file.is_file()}


def where(*countries):
    result = locations.served(*locations.setting())
    return [result[country] for country in countries]


with tempfile.TemporaryDirectory() as folder:
    locations.ROOT = pathlib.Path(folder)
    shutil.copytree(REAL / "config", locations.ROOT / "config")
    cells, _ = locations.table()
    assert {name: len(cell["countries"]) for name, cell in cells.items()}.keys() == {"eu", "us", "au"}
    assert "GE" in cells["eu"]["countries"] and cells["us"]["countries"] == ["US", "CA"] and cells["au"]["account"] == "production-au"

    # A known beginning, whatever the repository has now.
    run("all")
    run("development", "ap-south-1")
    start = files()
    assert where("DE", "US", "NZ", locations.OTHERS) == ["eu", "us", "au", "eu"]
    assert run("all") == (0, "Nothing to change\n") and files() == start

    # A dry run writes nothing. One command and back.
    code, output = run("single", "eu", "--with-development", "--dry-run")
    assert code == 0 and "us -> eu: US, CA" in output and "ap-south-1 -> eu-west-1" in output and files() == start
    assert run("single", "eu", "--with-development")[0] == 0
    assert where("DE", "US", "NZ", locations.OTHERS) == ["eu"] * 4 and locations.open_accounts() == ["production-eu"]
    assert locations.region_of("development") == "eu-west-1"
    assert re.search(r'development\s*= \["eu-west-1", "us-east-1"\]', locations.read("config/common.tfvars"))
    assert run("all")[0] == 0 and run("development", "ap-south-1")[0] == 0
    assert files() == start, "the way back does not restore the files"

    # Another location: it also serves the countries that are in no list.
    assert run("single", "au")[0] == 0 and where("DE", "US", locations.OTHERS) == ["au"] * 3
    run("single", "us", "--with-development")
    assert '["us-east-1"]' in locations.read("config/common.tfvars").split("development   = ")[-1].split("\n")[0]
    run("all")
    run("development", "ap-south-1")

    # Country by country.
    run("single", "eu")
    assert run("open", "us", "CA")[0] == 0
    assert where("US", "CA", "AU") == ["eu", "us", "eu"] and locations.setting() == (["eu", "us"], {"US": "eu"})
    assert "do not belong" in run("open", "au", "US")[1]
    run("open", "au", "NZ")
    assert where("US", "CA", "AU", "NZ") == ["eu", "us", "eu", "au"]
    run("open", "us")
    assert where("US", "CA", "AU", "NZ") == ["us", "us", "eu", "au"]
    run("open", "au")
    assert files() == start

    # With real accounts a person has to confirm. A refusal writes nothing at all.
    common = locations.ROOT / "config/common.tfvars"
    common.write_text(common.read_text().replace('"1111111111', '"2222222222'))
    start = files()
    code, output = run("single", "eu", "--with-development")
    assert code == 2 and "orders been moved" in output and "bucket of its state" in output and files() == start
    assert run("single", "eu", "--confirmed")[0] == 0 and files() != start

    # Wrong input.
    before = files()
    assert run("development", "Ireland")[0] == 2 and run("development", "ap-southeast-1")[0] == 2 and run("single", "testing")[0] == 2
    assert files() == before

    # Terraform would write the files in the same form.
    if shutil.which("terraform"):
        run("single", "eu", "--confirmed")
        run("open", "us", "CA", "--confirmed")
        subprocess.run(["terraform", "fmt", "-check", "-diff", str(locations.ROOT / "config")], check=True)
print("Change of locations is correct")
