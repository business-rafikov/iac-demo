#!/usr/bin/env python3
"""From which locations customers are served. Changes only files in config/, nothing in AWS.

  scripts/locations.py status                          who is served where
  scripts/locations.py single <cell>                   everybody from one location
  scripts/locations.py all                             every country from its own location
  scripts/locations.py open <cell> [country ...]       one more location; with countries: only these
                                                       go there, its other countries stay where they are
  scripts/locations.py development <region>            place of the environment development

Options: --with-development  (single) puts development into the same region too
         --dry-run           only shows what would change
         --confirmed         needed as soon as real accounts are entered, because customer
                             data does not move by itself

Documentation: claude/locations.md
"""
import argparse
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SETTING = "config/locations.tfvars"
OTHERS = "all other countries"
HEADER = """# From which locations customers are served. Written by scripts/locations.py: claude/locations.md.
# open: production cells to which visitors are sent. A cell is built before it is opened.
# still_served_by: countries whose customers have not moved to their own cell yet.
"""


def read(name):
    return (ROOT / name).read_text()


def block(text, name):
    """The contents of name = { ... } or name = [ ... ], also over several lines."""
    begin = re.search(rf"^\s*{re.escape(name)}\s*=\s*([\[{{])", text, re.M)
    if not begin:
        sys.exit(f"{name} was not found in config/")
    depth = 0
    for position in range(begin.start(1), len(text)):
        depth += {"{": 1, "[": 1, "}": -1, "]": -1}.get(text[position], 0)
        if not depth:
            return text[begin.end(1):position]
    sys.exit(f"{name} has no end")


def without_comments(text):
    return re.sub(r"#.*", "", text)


def value(text, name):
    return re.search(rf'^\s*{re.escape(name)}\s*=\s*"([^"]*)"', text, re.M).group(1)


def table():
    """Public cells with account and countries, the cell for all other countries."""
    text = without_comments(read("config/cells.tfvars"))
    cells = {}
    for name in re.findall(r"^\s*([\w-]+)\s*=\s*\{\s*account|^\s*([\w-]+)\s*=\s*\{\s*$", block(text, "cells"), re.M):
        name = name[0] or name[1]
        content = block(text, name)
        countries = re.findall(r'"([^"]+)"', block(content, "countries") if "\n" in content else content.split("countries")[1])
        if countries:
            cells[name] = {"account": re.search(r'account\s*=\s*"([^"]+)"', content).group(1), "countries": countries}
    return cells, value(text, "default_cell")


def setting():
    text = without_comments(read(SETTING))
    return re.findall(r'"([^"]+)"', block(text, "open")), dict(re.findall(r'(\w+)\s*=\s*"([^"]+)"', block(text, "still_served_by")))


def write_setting(opened, waiting):
    order = [cell for cell in table()[0] if cell in opened]
    names = ", ".join(f'"{cell}"' for cell in order)
    if waiting:
        rows = "".join(f'    {country} = "{cell}"\n' for country, cell in sorted(waiting.items()))
        still = "{\n" + rows + "  }"
    else:
        still = "{}"
    space = "" if waiting else " " * 11
    (ROOT / SETTING).write_text(f"{HEADER}locations = {{\n  open{space} = [{names}]\n  still_served_by = {still}\n}}\n")


def served(opened, waiting):
    """Country -> cell. The same rules as in stacks/shared/router.tf."""
    cells, default = table()
    default = default if default in opened else next(cell for cell in cells if cell in opened)
    result = {OTHERS: default}
    for name, cell in cells.items():
        for country in cell["countries"]:
            result[country] = waiting.get(country, name if name in opened else default)
    return result


def open_accounts():
    """Production accounts that serve customers, for scripts/costs.py."""
    cells, _ = table()
    return [cells[cell]["account"] for cell in cells if cell in setting()[0]]


def reports_account():
    """Production account with the reporting database, for scripts/costs.py. The same rule as in stacks/cell/locations.tf."""
    cells, _ = table()
    opened, chosen = setting()[0], value(without_comments(read("config/cells.tfvars")), "reports_cell")
    return cells[chosen if chosen in opened else opened[0]]["account"]


def region_of(account):
    return value(read(f"config/environments/{account}/account.tfvars"), "region")


def is_real(account):
    return not value(read("config/common.tfvars"), account).startswith("1111111111")


def move_development(region, dry_run):
    """Returns whether something changes. The region stands in two files that belong to different stacks."""
    if not re.fullmatch(r"[a-z]{2}(-[a-z]+)+-\d", region):
        sys.exit(f"Not a region: {region}")
    old = region_of("development")
    if old == region:
        return False
    if value(read("config/environments/development/cell.tfvars"), "second_region") == region:
        sys.exit(f"{region} is second_region of development: change that value in its cell.tfvars first")
    if dry_run:
        print(f"development: {old} -> {region}")
    else:
        file = ROOT / "config/environments/development/account.tfvars"
        file.write_text(re.sub(r'^(region\s*=\s*)"[^"]*"', rf'\1"{region}"', file.read_text(), flags=re.M))
        regions = ", ".join(f'"{name}"' for name in dict.fromkeys([region, "us-east-1"]))  # the second for CloudFront
        file = ROOT / "config/common.tfvars"
        file.write_text(re.sub(r"^(\s*development\s*=\s*)\[[^\]]*\]", rf"\1[{regions}]", file.read_text(), flags=re.M))
    return True


def show(opened, waiting):
    cells, _ = table()
    result = served(opened, waiting)
    for name, cell in cells.items():
        countries = [country for country, where in result.items() if where == name]
        state = "open" if name in opened else "closed: no visitors are sent there"
        print(f"{name} ({region_of(cell['account'])}): {state}" + (f"\n    {', '.join(countries)}" if countries else ""))
    print(f"development: {region_of('development')}")


def target(options, opened, waiting):
    """The setting that the command asks for."""
    cells, _ = table()
    if options.command == "single":
        return [options.cell], {}
    if options.command == "all":
        return list(cells), {}
    if options.command == "open":
        own = cells[options.cell]["countries"]
        if unknown := set(options.countries) - set(own):
            sys.exit(f"{', '.join(sorted(unknown))} do not belong to {options.cell}")
        before = served(opened, waiting)
        waiting = {country: cell for country, cell in waiting.items() if country not in own}
        if options.countries:
            waiting |= {country: before[country] for country in own if country not in options.countries and before[country] != options.cell}
        return sorted({*opened, options.cell}), waiting
    return opened, waiting


def main(arguments=None):
    cells, _ = table()
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status")
    for name in ("single", "all", "open", "development"):
        command = commands.add_parser(name)
        if name in ("single", "open"):
            command.add_argument("cell", choices=list(cells))
        if name == "open":
            command.add_argument("countries", nargs="*")
        if name == "development":
            command.add_argument("region")
        if name == "single":
            command.add_argument("--with-development", action="store_true")
        command.add_argument("--dry-run", action="store_true")
        command.add_argument("--confirmed", action="store_true")
    options = parser.parse_args(arguments)
    opened, waiting = setting()
    if options.command == "status":
        show(opened, waiting)
        return 0

    new_opened, new_waiting = target(options, opened, waiting)
    before, after = served(opened, waiting), served(new_opened, new_waiting)
    region = None
    if options.command == "development":
        region = options.region
    elif options.command == "single" and options.with_development:
        region = region_of(cells[options.cell]["account"])

    # First only look: nothing may be written if the change is refused.
    moves = {}
    for country in before:
        if before[country] != after[country]:
            moves.setdefault((before[country], after[country]), []).append(country)
    for (old, new), countries in moves.items():
        print(f"{old} -> {new}: {', '.join(countries)}")
    moved = bool(region) and move_development(region, dry_run=True)
    if not moves and not moved and (set(opened), waiting) == (set(new_opened), new_waiting):
        print("Nothing to change")
        return 0
    if options.dry_run:
        return 0
    questions = []
    if moves and any(is_real(cells[cell]["account"]) for pair in moves for cell in pair):
        questions.append("Do these countries have no customers yet, or have their accounts and orders been moved? Is the new location built?")
    if moved and is_real("development"):
        questions.append("Has development been removed in its old region, with the bucket of its state?")
    if questions and not options.confirmed:
        print("Not changed. Customer data and servers do not move by themselves:\n  " + "\n  ".join(questions)
              + "\nRead claude/locations.md, then repeat the command with --confirmed", file=sys.stderr)
        return 2

    if (set(opened), waiting) != (set(new_opened), new_waiting):
        write_setting(new_opened, new_waiting)
    if moved:
        move_development(region, dry_run=False)
    print("\nWritten to config/. Next: commit, then Plan and Apply")
    if moved:
        print("  management organization   permits the new region of development")
        print("  security security, then development account and cell: build it anew")
    if moves:
        print("  shared shared             sends the visitors to their location")
    return 0


if __name__ == "__main__":
    sys.exit(main())
