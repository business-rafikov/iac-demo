#!/usr/bin/env python3
"""Causes critical situations in a real environment on purpose and measures the recovery.

  emulators/emulate.py list                                   all situations
  emulators/emulate.py run <account> <situation> [target]     cause one
  emulators/emulate.py all <account>                          all, one after the other
  emulators/emulate.py status <account>                       is one active?
  emulators/emulate.py stop <account>                         end the active one, from any computer

Options: --trial (only shows the changes), --minutes N (how long it lasts), --despite-alarms

Needs a login to the account with the right "emulation". Documentation: claude/emulators.md
"""
import argparse
import signal
import sys
import time

import core
from situations import ALL


def show_list():
    for situation in ALL.values():
        length = f"{situation.minutes} min" if situation.minutes else "one blow"
        print(f"{situation.name}\n    {situation.title}. {length}." + (f"\n    Targets: {', '.join(situation.targets)}" if situation.targets else ""))


def confirm(environment, text):
    if environment.trial:
        return
    print(text)
    if environment.kind == "production":
        print("THIS IS PRODUCTION. Go on only before its launch or in an agreed test window.")
    if input(f"Type {environment.account} to begin: ").strip() != environment.account:
        raise core.Refused("Not confirmed")


def one(environment, situation, target, minutes, starter):
    print(f"\n{situation.title}: {situation.name} {target or ''}")
    result = core.carry_out(environment, situation, target, situation.minutes if minutes is None else minutes, starter)
    if environment.trial:
        return True
    core.report(result, starter)
    for problem in result.problems:
        print(f"  Problem: {problem}")
    print(f"  {'Passed' if not result.problems else 'NOT PASSED'}. Check: {situation.look}")
    return not result.problems


def run(environment, options, starter):
    situation = ALL[options.situation]
    target = options.target or (situation.targets[0] if situation.targets else None)
    if target is not None and target not in situation.targets:
        raise core.Refused(f"{situation.name} knows these targets: {', '.join(situation.targets) or 'none'}")
    if options.minutes is not None and not (situation.minutes and 1 <= options.minutes <= max(60, situation.minutes)):
        raise core.Refused(f"{situation.name} cannot last {options.minutes} minutes")
    core.check(environment, options.despite_alarms)
    confirm(environment, f"{situation.title} in {environment.account} ({target or 'no target'}). Tell the team before.")
    return one(environment, situation, target, options.minutes, starter)


def everything(environment, options, starter):
    core.check(environment, options.despite_alarms)
    confirm(environment, f"All {len(ALL)} situations in {environment.account}, one after the other, for several hours. Tell the team before.")
    results = {}
    for situation in ALL.values():
        try:
            core.check(environment, options.despite_alarms)
            results[situation.name] = "passed" if one(environment, situation, situation.targets[0] if situation.targets else None, None, starter) else "NOT PASSED"
        except core.Refused as reason:
            results[situation.name] = f"left out: {reason}"
        if results[situation.name] == "NOT PASSED" and not (core.steady(environment) and not core.remembered(environment)):
            print("The environment has not recovered: the rest is left out")
            break
    print("\n" + "\n".join(f"{name}: {result}" for name, result in results.items()))
    return "NOT PASSED" not in results.values()


def stop(environment):
    active = core.remembered(environment)
    if not active:
        print("Nothing is active")
        return True
    situation = ALL[active["situation"]]
    result = core.Result(situation, environment, active["target"], core.now(), time.monotonic(), set(), core.raised_now(environment.alarms()))
    core.bring_back(environment, situation, active["target"], active["notes"], result)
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
            command.add_argument("situation", choices=list(ALL))
            command.add_argument("target", nargs="?")
            command.add_argument("--minutes", type=int)
        if name in ("run", "all"):
            command.add_argument("--trial", action="store_true")
            command.add_argument("--despite-alarms", action="store_true")
    options = parser.parse_args(arguments)
    if options.command == "list":
        show_list()
        return 0
    environment = core.Environment(options.account, getattr(options, "trial", False))
    # A closed terminal ends the situation in the same way as Ctrl+C.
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
        print(f"Interrupted: {error}\nLook whether a situation is still active: emulators/emulate.py status {options.account}\n"
              f"If it is, end it: emulators/emulate.py stop {options.account}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
