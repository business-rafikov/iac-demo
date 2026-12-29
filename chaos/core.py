"""Common parts of all chaos experiments: safety, calls of AWS, measuring, report."""
import dataclasses
import datetime
import fnmatch
import json
import pathlib
import os
import re
import signal
import subprocess
import time
from collections.abc import Callable

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPORTS = ROOT / "chaos" / "reports"
GLOBAL = "us-east-1"  # CloudFront and Route 53 report only there
EVERY = 15  # seconds between two looks


class Refused(Exception):
    """The experiment is not started, nothing was changed."""


class AwsError(Exception):
    """AWS refused a call."""


def value(name, file):
    found = re.search(rf'^\s*{re.escape(name)}\s*=\s*"([^"]*)"', (ROOT / "config" / file).read_text(), re.M)
    return found.group(1) if found else None


def environments():
    return sorted(file.parent.name for file in (ROOT / "config/environments").glob("*/cell.tfvars"))


def allowed_accounts():
    text = re.search(r"^chaos_accounts\s*=\s*\[([^\]]*)\]", (ROOT / "config/chaos.tfvars").read_text(), re.M)
    return re.findall(r'"([^"]+)"', text.group(1)) if text else []


def run_aws(command):
    try:
        result = subprocess.run(command, capture_output=True, text=True, env=os.environ | {"AWS_PAGER": ""})
    except FileNotFoundError:
        raise Refused("The program aws is missing: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html") from None
    if result.returncode:
        raise AwsError(result.stderr.strip() or f"aws ended with code {result.returncode}")
    return json.loads(result.stdout) if result.stdout.strip() else {}


@dataclasses.dataclass
class Environment:
    """One environment in AWS. read() looks, change() changes and only prints in a dry run."""
    account: str
    dry_run: bool = False

    def __post_init__(self):
        folder = f"environments/{self.account}"
        self.cell = value("cell", f"{folder}/cell.tfvars")
        self.region = value("region", f"{folder}/account.tfvars")
        self.kind = value("environment", f"{folder}/account.tfvars")
        self.project = value("project", "common.tfvars")
        self.number = value(self.account, "common.tfvars")
        self.website = f"{self.cell}.{value('domain', 'common.tfvars')}"
        self.prefix = f"{self.project}-{self.cell}"
        self.parameter = f"/{self.prefix}/chaos"

    def _command(self, words, options, region):
        command = ["aws", *words.split(), "--region", region or self.region, "--output", "json"]
        for name, content in options.items():
            option = "--" + name.replace("_", "-")
            if content is True:
                command.append(option)
            elif isinstance(content, (list, tuple)):
                command += [option, *map(str, content)]
            elif isinstance(content, dict):
                command += [option, json.dumps(content)]
            else:
                command += [option, str(content)]
        return command

    def read(self, words, region=None, **options):
        return run_aws(self._command(words, options, region))

    def change(self, words, region=None, **options):
        command = self._command(words, options, region)
        shown = " ".join(word if len(word) < 90 else word[:87] + "..." for word in command)
        print(f"  {'would run' if self.dry_run else 'runs'}: {shown}")
        return {} if self.dry_run else run_aws(command)

    def script(self, *words):
        """Starts one of the scripts of this repository, as a person would do."""
        print(f"  {'would run' if self.dry_run else 'runs'}: {' '.join(words)}")
        if not self.dry_run:
            result = subprocess.run([str(ROOT / words[0]), *words[1:]], capture_output=True, text=True)
            if result.returncode:
                raise AwsError(result.stderr.strip() or result.stdout.strip())

    # --- Services ---

    def services(self):
        names = self.read("ecs list-services", cluster=self.prefix).get("serviceArns", [])
        found = []
        for start in range(0, len(names), 10):
            found += self.read("ecs describe-services", cluster=self.prefix, services=names[start:start + 10])["services"]
        return found

    def service(self, name):
        found = self.read("ecs describe-services", cluster=self.prefix, services=[name])["services"]
        if not found or found[0]["status"] != "ACTIVE":
            raise Refused(f"There is no service {name}")
        return found[0]

    # --- Alarms ---

    def alarms(self):
        """Names of all alarms of this environment with their state, from both regions."""
        found = {}
        for region in sorted({self.region, GLOBAL}):
            for alarm in self.read("cloudwatch describe-alarms", region, alarm_name_prefix=f"{self.prefix}-").get("MetricAlarms", []):
                found[alarm["AlarmName"]] = {"state": alarm["StateValue"], "region": region, "topics": alarm.get("AlarmActions", [])}
        return found


@dataclasses.dataclass
class Experiment:
    """One experiment: the fault, the hypothesis, the rollback, and how to recognize the steady state again."""
    name: str
    title: str
    hypothesis: str  # what should be true; a person checks it, because the script sees only services and alarms
    runbook: str  # section in claude/runbooks.md
    prepare: Callable  # (environment, target) -> notes that rollback() needs; changes nothing
    inject: Callable  # (environment, target, notes): causes the fault
    rollback: Callable = None  # (environment, target, notes); None: the fault ends by itself
    recovered: Callable = None  # (environment, target, notes) -> bool: a part of the steady state that services and alarms do not show
    done: Callable = None  # (environment, target, notes) -> bool: enough seen, end it before the time is over
    targets: tuple = ()
    alarms: Callable = lambda target: []  # patterns of alarms that have to be raised
    minutes: int = 0  # how long the fault lasts; 0: a single event
    patience: int = 30  # minutes until the steady state has to return


# --- Before -----------------------------------------------------------------


def check(environment, despite_alarms=False):
    """Refuses wrong accounts, sleeping environments and environments that already have a problem."""
    if environment.account not in allowed_accounts():
        raise Refused(f"{environment.account} is not in config/chaos.tfvars. Never add an account that serves customers")
    if environment.number is None or environment.number.startswith("1111111111"):
        raise Refused("config/common.tfvars still contains example accounts: README.md, section Setup")
    login = environment.read("sts get-caller-identity")["Account"]
    if login != environment.number:
        raise Refused(f"You are logged in to account {login}, but {environment.account} is {environment.number}")
    services = environment.services()
    if not any(service["runningCount"] for service in services):
        raise Refused("No service is running. Outside office hours this environment sleeps")
    busy = [service["serviceName"] for service in services if len(service.get("deployments", [])) > 1]
    if busy:
        raise Refused(f"A release is running: {', '.join(busy)}. Wait for its end")
    raised = sorted(raised_now(environment.alarms()))
    if raised and not despite_alarms:
        raise Refused("There are alarms already, so nothing could be measured: " + ", ".join(raised))


def raised_now(alarms):
    return {name for name, alarm in alarms.items() if alarm["state"] == "ALARM"}


def steady(environment):
    return all(service["runningCount"] == service["desiredCount"] and len(service.get("deployments", [])) <= 1
               for service in environment.services())


# --- State ------------------------------------------------------------------
# The notes for the rollback are in AWS and not on the computer: anybody can end the
# experiment with "stop", also if the computer that started it is gone.


def remember(environment, experiment, target, notes, starter):
    content = {"experiment": experiment.name, "target": target, "notes": notes, "starter": starter, "time": now().isoformat(timespec="seconds")}
    try:
        environment.change("ssm put-parameter", name=environment.parameter, type="String", value=json.dumps(content))
    except AwsError as error:
        if "ParameterAlreadyExists" in str(error):
            raise Refused(f"Another experiment is active. Look at it with: chaos/chaos.py status {environment.account}") from None
        raise


def remembered(environment):
    try:
        return json.loads(environment.read("ssm get-parameter", name=environment.parameter)["Parameter"]["Value"])
    except AwsError as error:
        if "ParameterNotFound" in str(error):
            return None
        raise


def forget(environment):
    environment.change("ssm delete-parameter", name=environment.parameter)


# --- During -----------------------------------------------------------------


def now():
    return datetime.datetime.now(datetime.UTC)


def matching(patterns, names, prefix):
    return {name for name in names for pattern in patterns if fnmatch.fnmatch(name, f"{prefix}-{pattern}")}


@dataclasses.dataclass
class Result:
    experiment: Experiment
    environment: Environment
    target: str
    started: datetime.datetime
    clock: float
    expected: set
    already: set  # raised before the start, not a result of the experiment
    raised: dict = dataclasses.field(default_factory=dict)  # alarm -> seconds after the start
    ended: float = None
    recovered: float = None
    problems: list = dataclasses.field(default_factory=list)

    def elapsed(self):
        return time.monotonic() - self.clock

    def look_at_alarms(self):
        current = self.environment.alarms()
        for name, alarm in current.items():
            if alarm["state"] == "ALARM" and name not in self.raised and name not in self.already:
                self.raised[name] = self.elapsed()
                print(f"  {clock(self.elapsed())} alarm: {name}{'' if name in self.expected else ' (not on the list of this experiment)'}")
        return current


def clock(seconds):
    return f"{int(seconds) // 60}:{int(seconds) % 60:02d}"


def carry_out(environment, experiment, target, minutes, starter):
    """Injects the fault, watches, rolls back in any case and waits for the steady state."""
    notes = experiment.prepare(environment, target)
    before = environment.alarms()
    result = Result(experiment, environment, target, now(), time.monotonic(), matching(experiment.alarms(target), before, environment.prefix),
                    raised_now(before))
    if environment.dry_run:
        experiment.inject(environment, target, notes)
        print(f"  Expected alarms: {', '.join(sorted(result.expected)) or 'none in CloudWatch'}")
        return result
    remember(environment, experiment, target, notes, starter)
    try:
        experiment.inject(environment, target, notes)
        while result.elapsed() < minutes * 60:
            time.sleep(EVERY)
            result.look_at_alarms()
            if experiment.done and experiment.done(environment, target, notes):
                break
    except KeyboardInterrupt:
        result.problems.append("Ended early by hand")
    except AwsError as error:
        result.problems.append(f"AWS refused a call: {error}")
    finally:
        # Also after an error in the middle: rollback() copes with parts that were not injected.
        roll_back(environment, experiment, target, notes, result)
    return result


def roll_back(environment, experiment, target, notes, result):
    result.ended = result.elapsed()
    print(f"  {clock(result.ended)} rollback begins")
    # Pressing Ctrl+C again must not interrupt the rollback.
    usual = {kind: signal.signal(kind, signal.SIG_IGN) for kind in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
    try:
        if experiment.rollback:
            experiment.rollback(environment, target, notes)
        # Only now are the notes no longer needed.
        forget(environment)
    finally:
        for kind, handler in usual.items():
            signal.signal(kind, handler)
    limit = result.ended + experiment.patience * 60
    while True:
        time.sleep(EVERY)
        alarms = result.look_at_alarms()
        quiet = all(alarms.get(name, {}).get("state") != "ALARM" for name in result.raised)
        if quiet and steady(environment) and (not experiment.recovered or experiment.recovered(environment, target, notes)):
            result.recovered = result.elapsed()
            print(f"  {clock(result.recovered)} steady state again")
            break
        if result.elapsed() > limit:
            result.problems.append(f"Not recovered after {experiment.patience} minutes. Runbook: claude/runbooks.md#{experiment.runbook}")
            break
    for name in sorted(result.expected - set(result.raised)):
        result.problems.append(f"The alarm {name} was not raised")


# --- After ------------------------------------------------------------------


def report(result, starter):
    experiment, target = result.experiment, result.target
    lines = [
        f"# {experiment.title}", "",
        f"- Environment: {result.environment.account}", f"- Experiment: {experiment.name} {target or ''}".rstrip(),
        f"- Started: {result.started:%Y-%m-%d %H:%M} UTC by {starter}",
        f"- Rollback began after: {clock(result.ended)}",
        f"- Steady state again after: {clock(result.recovered) if result.recovered else 'not reached'}",
        f"- Result: {'passed' if not result.problems else 'NOT PASSED'}", "",
        *[f"- Problem: {problem}" for problem in result.problems], "",
        "| Alarm | Raised after | Expected |", "|---|---|---|",
        *[f"| {name} | {clock(seconds)} | {'yes' if name in result.expected else 'no'} |" for name, seconds in result.raised.items()], "",
        "## Hypothesis, to check by a person", "", f"- [ ] {experiment.hypothesis}",
        "- [ ] The alarms arrived by e-mail, in Telegram and, in production, at the on-call service",
        f"- [ ] The runbook helped: claude/runbooks.md#{experiment.runbook}", "",
    ]
    REPORTS.mkdir(exist_ok=True)
    file = REPORTS / f"{result.started:%Y-%m-%d-%H%M%S}-{result.environment.account}-{experiment.name}.md"
    file.write_text("\n".join(lines))
    print(f"  Report: {file.relative_to(ROOT) if file.is_relative_to(ROOT) else file}")
