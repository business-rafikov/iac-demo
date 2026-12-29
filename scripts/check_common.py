"""What stands in several files must agree: claude/architecture.md, Identical files."""
import pathlib
import re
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

# Versions and the list of tests stand in several places that cannot read each other.
version = (root / ".terraform-version").read_text().strip()
workflows = {path.name: path.read_text() for path in sorted((root / ".github/workflows").glob("*.yml"))}
for name, text in workflows.items():
    if wrong := set(re.findall(r"terraform_version:\s*(\S+)", text)) - {version}:
        sys.exit(f"{name} uses Terraform {', '.join(wrong)}, .terraform-version says {version}")
providers = {re.search(r'source\s*=\s*"hashicorp/aws"\s*version\s*=\s*"([^"]+)"', (stack / "versions.tf").read_text()).group(1) for stack in stacks}
if len(providers) != 1:
    sys.exit(f"The stacks use different versions of the AWS provider: {', '.join(sorted(providers))}")
make = set(re.findall(r"[\w-]+:[\w-]+", re.search(r"^TARGETS = ((?:.*\\\n)*.*)", (root / "Makefile").read_text(), re.M).group(1)))
matrix = {":".join(pair) for pair in re.findall(r"^ {10}- ([\w-]+) ([\w-]+)$", workflows["check.yml"], re.M)}
if make != matrix:
    sys.exit(f"Makefile and check.yml test different stacks: {', '.join(sorted(make ^ matrix))}")
print(f"Terraform {version}, provider {providers.pop()} and {len(make)} test targets agree")
