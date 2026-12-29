"""Writes the alarm of the nightly comparison (Drift) from the jobs of its run.

  gh api "repos/<owner>/<repository>/actions/runs/<run>/jobs?per_page=100" | python3 scripts/drift_report.py <address of the run>

The text up to the first colon also goes to Telegram (modules/alarm-channel), therefore it
names every environment.
"""
import json
import re
import sys

# Names in .github/workflows/drift.yml; scripts/test_drift_report.py compares them.
JOB = re.compile(r"(?P<stack>\S+) in (?P<account>\S+)")
DIFFERENCES = "Differences between code and AWS"


def by_account(targets):
    """[(production-eu, cell), (production-eu, account)] -> production-eu (account, cell)"""
    accounts = {}
    for account, stack in targets:
        accounts.setdefault(account, set()).add(stack)
    return ", ".join(f"{account} ({', '.join(sorted(stacks))})" for account, stacks in sorted(accounts.items()))


def report(jobs, address):
    different, failed = [], []
    for job in jobs:
        name = JOB.fullmatch(job["name"])
        if not name or job["conclusion"] == "success":
            continue
        target = (name["account"], name["stack"])
        found = any(step["name"] == DIFFERENCES and step["conclusion"] == "failure" for step in job.get("steps") or [])
        # Jobs that are still running are those of the report itself.
        if found:
            different.append(target)
        elif job["conclusion"]:
            failed.append(target)
    parts = []
    if different:
        parts.append(f"AWS differs from the code in {by_account(different)}")
    if failed:
        parts.append(f"AWS could not be compared with the code in {by_account(failed)}")
    if not parts:
        parts.append("The nightly comparison of AWS with the code could not start")
    return f"{'; '.join(parts)}: {address}\nRunbook: claude/runbooks.md#drift\n"


if __name__ == "__main__":
    print(report(json.load(sys.stdin)["jobs"], sys.argv[1]), end="")
