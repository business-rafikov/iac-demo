"""Signs of an attack, too many requests from one address, use of emergency access."""
import concurrent.futures
import time
import urllib.error
import urllib.request

from core import Experiment, Refused

FINDING = "CryptoCurrency:EC2/BitcoinTool.B!DNS"


def finding_prepare(environment, target):
    detectors = environment.read("guardduty list-detectors")["DetectorIds"]
    if not detectors:
        raise Refused("GuardDuty does not run in this account")
    return {"detector": detectors[0]}


def finding_inject(environment, target, notes):
    environment.change("guardduty create-sample-findings", detector_id=notes["detector"], finding_types=[FINDING])


# --- Emergency access: the toolbox starts, the alarm has to arrive ---


def toolboxes(environment):
    return environment.read("ecs list-tasks", cluster=environment.prefix, family=f"{environment.prefix}-toolbox")["taskArns"]


def toolbox_prepare(environment, target):
    if toolboxes(environment):
        raise Refused("A toolbox is running already: somebody may be working in an incident")
    return {}


def toolbox_rollback(environment, target, notes):
    for task in toolboxes(environment):
        environment.change("ecs stop-task", cluster=environment.prefix, task=task, reason="End of the chaos experiment")


# --- Too many requests from one address ---
# Only the own website, only from this computer, never more requests than the limit needs.

LIMIT = 3000  # requests of one address in 5 minutes: edge.rate_limit
MOST = 2 * LIMIT


def answer(address):
    try:
        with urllib.request.urlopen(urllib.request.Request(address, headers={"User-Agent": "chaos-experiment"}), timeout=10) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code
    except OSError:
        return None


def flood_prepare(environment, target):
    address = f"https://{environment.website}/healthz"
    first = answer(address)
    if first != 200:
        raise Refused(f"{address} answers {first or 'nothing'}, not 200. Environments that are not public permit only addresses under edge.preview_cidrs, without VPN")
    return {"address": address}


def flood_inject(environment, target, notes):
    if environment.dry_run:
        print(f"  would send up to {MOST} requests to {notes['address']}")
        return
    sent, started = 0, time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(20) as pool:
        while sent < MOST:
            answers = list(pool.map(answer, [notes["address"]] * 100))
            sent += len(answers)
            if 429 in answers:
                notes["refused"] = sent
                print(f"  refused after {sent} requests and {time.monotonic() - started:.0f} seconds")
                return
    # The firewall counts with a delay of up to some minutes.
    print(f"  {sent} requests sent, not refused yet")


def flood_done(environment, target, notes):
    if "refused" not in notes and answer(notes["address"]) == 429:
        notes["refused"] = MOST
        print("  refused now")
    return "refused" in notes


EXPERIMENTS = [
    Experiment(
        name="attack-finding", title="GuardDuty reports an attack (an example, marked [SAMPLE])", runbook="emergency-access",
        hypothesis="The security alarm arrived within 15 minutes. If the same example was reported in the last hours, GuardDuty sends it later",
        prepare=finding_prepare, inject=finding_inject,
    ),
    Experiment(
        name="emergency-access", title="Somebody uses the emergency access", runbook="emergency-access", minutes=2,
        hypothesis="The alarm Direct access named you within 5 minutes",
        prepare=toolbox_prepare, inject=lambda environment, target, notes: environment.script("scripts/run-task.sh", environment.account, "toolbox"),
        rollback=toolbox_rollback, recovered=lambda environment, target, notes: not toolboxes(environment),
    ),
    Experiment(
        name="request-flood", title="One address sends too many requests", runbook="overuse", minutes=5,
        hypothesis="The output above says refused. Other addresses were still served. Your own address stays refused for some minutes",
        prepare=flood_prepare, inject=flood_inject, done=flood_done, recovered=lambda environment, target, notes: answer(notes["address"]) == 200,
    ),
]
