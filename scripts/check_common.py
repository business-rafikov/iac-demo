"""Files that must be identical in every stack: claude/architecture.md, Identical files."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
stacks = [path for path in sorted((root / "stacks").iterdir()) if path.is_dir()]
for name in ("common.tf", "tests/mocks/aws.tfmock.hcl"):
    files = [stack / name for stack in stacks]
    if missing := [str(file.relative_to(root)) for file in files if not file.is_file()]:
        sys.exit(f"Missing: {', '.join(missing)}")
    if len({file.read_text() for file in files}) != 1:
        sys.exit(f"stacks/*/{name} differs between stacks: change all copies together")
    print(f"{name} is identical in {len(files)} stacks")
