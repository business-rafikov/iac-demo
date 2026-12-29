"""Links and anchors in the documentation must lead somewhere, also those in alarms."""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def anchors(path):
    result = set()
    for line in path.read_text().splitlines():
        if line.startswith("#"):
            text = re.sub(r"[`*]", "", line.lstrip("#").strip()).lower()
            result.add(re.sub(r"[^\w\- ]", "", text).replace(" ", "-"))
    return result


bad = []
documents = [ROOT / "README.md", ROOT / "CLAUDE.md", *sorted((ROOT / "claude").glob("*.md"))]
for document in documents:
    for target in re.findall(r"\]\(([^)\s]+)\)", document.read_text()):
        if target.startswith(("http://", "https://", "mailto:")):
            continue
        name, _, anchor = target.partition("#")
        path = (document.parent / name).resolve() if name else document
        if not path.exists():
            bad.append(f"{document.relative_to(ROOT)}: {target}")
        elif anchor and path.suffix == ".md" and anchor not in anchors(path):
            bad.append(f"{document.relative_to(ROOT)}: {target} (no such section)")

known = anchors(ROOT / "claude" / "runbooks.md")
sources = [*ROOT.glob("modules/**/*"), *ROOT.glob("stacks/*/*.tf")]
for source in sources:
    if ".terraform" in source.parts or source.suffix not in {".tf", ".yaml", ".tftpl"}:
        continue
    for anchor in re.findall(r"claude/runbooks\.md#([\w-]+)", source.read_text()):
        if anchor not in known:
            bad.append(f"{source.relative_to(ROOT)}: claude/runbooks.md#{anchor}")

readme = (ROOT / "README.md").read_text()
bad += [f"README.md does not list claude/{path.name}" for path in documents[2:] if f"claude/{path.name}" not in readme]
if bad:
    sys.exit("Broken references:\n" + "\n".join(sorted(set(bad))))
print(f"References in {len(documents)} documents are correct")
