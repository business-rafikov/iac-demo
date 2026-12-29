#!/usr/bin/env python3
"""Chaos experiments: injects faults into a real environment and measures the recovery.

  chaos/chaos.py list                                       all experiments
  chaos/chaos.py run <account> <experiment> [target]        run one
  chaos/chaos.py all <account>                              all, one after the other
  chaos/chaos.py status <account>                           is one active?
  chaos/chaos.py stop <account>                             end the active one, from any computer

Options: --dry-run (only shows the changes), --minutes N (how long it lasts), --despite-alarms

Needs a login to the account with the right "chaos". Documentation: claude/chaos-engineering.md
"""
import argparse
import signal
import sys
import time

import core
from experiments import ALL


def show_list():
    for experiment in ALL.values():
        length = f"{experiment.minutes} min" if experiment.minutes else "single event"
        print(f"{experiment.name}\n    {experiment.title}. {length}." + (f"\n    Targets: {', '.join(experiment.targets)}" if experiment.targets else ""))


def confirm(environment, text):
    if environment.dry_run:
        return
    print(text)
    if environment.kind == "production":
        print("THIS IS PRODUCTION. Go on only before its launch or in an agreed test window.")
    if input(f"Type {environment.account} to begin: ").strip() != environment.account:
        raise core.Refused("Not confirmed")


def one(environment, experiment, target, minutes, starter):
    print(f"\n{experiment.title}: {experiment.name} {target or ''}")
    result = core.carry_out(environment, experiment, target, experiment.minutes if minutes is None else minutes, starter)
    if environment.dry_run:
        return True
    core.report(result, starter)
    for problem in result.problems:
        print(f"  Problem: {problem}")
    print(f"  {'Passed' if not result.problems else 'NOT PASSED'}. Check: {experiment.hypothesis}")
    return not result.problems


def run(environment, options, starter):
    experiment = ALL[options.experiment]
    target = options.target or (experiment.targets[0] if experiment.targets else None)
    if target is not None and target not in experiment.targets:
        raise core.Refused(f"{experiment.name} knows these targets: {', '.join(experiment.targets) or 'none'}")
    if options.minutes is not None and not (experiment.minutes and 1 <= options.minutes <= max(60, experiment.minutes)):
        raise core.Refused(f"{experiment.name} cannot last {options.minutes} minutes")
    core.check(environment, options.despite_alarms)
    confirm(environment, f"{experiment.title} in {environment.account} ({target or 'no target'}). Tell the team before.")
    return one(environment, experiment, target, options.minutes, starter)


def everything(environment, options, starter):
    core.check(environment, options.despite_alarms)
    confirm(environment, f"All {len(ALL)} experiments in {environment.account}, one after the other, for several hours. Tell the team before.")
    results = {}
    for experiment in ALL.values():
        try:
            core.check(environment, options.despite_alarms)
            results[experiment.name] = "passed" if one(environment, experiment, experiment.targets[0] if experiment.targets else None, None, starter) else "NOT PASSED"
        except core.Refused as reason:
            results[experiment.name] = f"left out: {reason}"
        if results[experiment.name] == "NOT PASSED" and not (core.steady(environment) and not core.remembered(environment)):
            print("The environment has not recovered: the rest is left out")
            break
    print("\n" + "\n".join(f"{name}: {result}" for name, result in results.items()))
    return "NOT PASSED" not in results.values()


def stop(environment):
    active = core.remembered(environment)
    if not active:
        print("Nothing is active")
        return True
    experiment = ALL[active["experiment"]]
    result = core.Result(experiment, environment, active["target"], core.now(), time.monotonic(), set(), core.raised_now(environment.alarms()))
    core.roll_back(environment, experiment, active["target"], active["notes"], result)
    for problem in result.problems:
        print(f"  Problem: {problem}")
    return not result.problems


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("list")
    for name in ("run", "all", "status", "stop"):
        command = commands.add_parser(name)
        command.add_argument("account", choices=core.environments())
        if name == "run":
            command.add_argument("experiment", choices=list(ALL))
            command.add_argument("target", nargs="?")
            command.add_argument("--minutes", type=int)
        if name in ("run", "all"):
            command.add_argument("--dry-run", action="store_true")
            command.add_argument("--despite-alarms", action="store_true")
    options = parser.parse_args(arguments)
    if options.command == "list":
        show_list()
        return 0
    environment = core.Environment(options.account, getattr(options, "dry_run", False))
    # A closed terminal ends the experiment in the same way as Ctrl+C.
    for kind in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(kind, signal.default_int_handler)
    try:
        starter = environment.read("sts get-caller-identity")["Arn"].split("/")[-1]
        if options.command == "status":
            print(core.remembered(environment) or "Nothing is active")
            return 0
        if options.command == "stop":
            return 0 if stop(environment) else 1
        return 0 if (run if options.command == "run" else everything)(environment, options, starter) else 1
    except core.Refused as reason:
        print(f"Refused: {reason}", file=sys.stderr)
        return 2
    except (core.AwsError, KeyboardInterrupt) as error:
        print(f"Interrupted: {error}\nLook whether an experiment is still active: chaos/chaos.py status {options.account}\n"
              f"If it is, end it: chaos/chaos.py stop {options.account}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
