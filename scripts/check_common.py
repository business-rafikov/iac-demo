"""The file common.tf must be identical in every stack."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
files = sorted(root.glob("stacks/*/common.tf"))
stacks = [path for path in (root / "stacks").iterdir() if path.is_dir()]
contents = {path.read_text() for path in files}
if len(files) != len(stacks) or len(contents) != 1:
    sys.exit("stacks/*/common.tf is missing somewhere or differs")
print(f"common.tf is identical in {len(files)} stacks")
