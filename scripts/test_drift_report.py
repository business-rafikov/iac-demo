"""Tests scripts/drift_report.py, without network and AWS."""
import pathlib
import sys

sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "modules/alarm-channel/function"))
import drift_report  # noqa: E402
import forward  # noqa: E402

RUN = "https://github.com/o/r/actions/runs/1"


def job(name, conclusion, differences=None):
    steps = [{"name": "Compare", "conclusion": "success" if differences else conclusion}]
    return {"name": name, "conclusion": conclusion, "steps": steps + [{"name": drift_report.DIFFERENCES, "conclusion": differences or "skipped"}]}


text = drift_report.report([
    job("cell in production-eu", "failure", "failure"), job("account in production-eu", "failure", "failure"),
    job("shared in shared", "success"), job("cell in testing", "failure"), job("backup in backup", "cancelled"),
    {"name": "Send the alarm", "conclusion": None, "steps": []}], RUN)
title = "AWS differs from the code in production-eu (account, cell); AWS could not be compared with the code in backup (backup), testing (cell)"
assert text.startswith(f"{title}: {RUN}\n") and "shared" not in text

# Telegram shows the same environments and the way to the runbook.
alarm = forward.describe("ALL ACCOUNTS warning", text, "warning")
assert alarm["title"] == title and alarm["runbook"] == "claude/runbooks.md#drift" and not alarm["critical"]
assert "could not start" in drift_report.report([], RUN)

# All accounts and stacks at once are not cut off.
accounts = [path.name for path in (ROOT / "config/environments").iterdir() if path.is_dir()]
everything = [job(f"{stack} in {account}", "failure", "failure") for account in accounts for stack in ("account", "cell")]
title = forward.describe("", drift_report.report(everything, RUN), "warning")["title"]
assert all(f"{account} (account, cell)" in title for account in accounts), title

# The names have to be the same as in the workflow.
workflow = (ROOT / ".github/workflows/drift.yml").read_text()
assert f"- name: {drift_report.DIFFERENCES}\n" in workflow
assert "name: ${{ matrix.target.stack }} in ${{ matrix.target.account }}\n" in workflow
print("drift report: all checks passed")
