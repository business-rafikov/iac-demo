"""Do alarms reach people? One alarm of each topic is raised by hand, without any fault behind it."""
from core import GLOBAL, Experiment, Refused, now


def drill_prepare(environment, level):
    chosen = {}
    for name, alarm in environment.alarms().items():
        for topic in alarm["topics"]:
            wanted = f"{environment.prefix}-{level}" + ("-global" if topic.endswith("-global") else "")
            # Alarms on errors would return a release that is running.
            if topic.endswith(f":{wanted}") and not name.endswith("-5xx"):
                chosen.setdefault(topic, {"name": name, "region": alarm["region"]})
    if not chosen:
        raise Refused(f"No alarm of the level {level}")
    return {"alarms": list(chosen.values()), "since": now().isoformat(timespec="seconds")}


def drill_inject(environment, level, notes):
    for alarm in notes["alarms"]:
        environment.change("cloudwatch set-alarm-state", alarm["region"], alarm_name=alarm["name"], state_value="ALARM", state_reason="Chaos experiment, no real fault")


def drill_sent(environment, level, notes):
    """CloudWatch writes down whether it could hand the alarm over to the topic."""
    for alarm in notes["alarms"]:
        entries = environment.read("cloudwatch describe-alarm-history", alarm["region"], alarm_name=alarm["name"], history_item_type="Action", start_date=notes["since"])
        if not any("Successfully executed action" in entry["HistorySummary"] for entry in entries.get("AlarmHistoryItems", [])):
            return False
    return True


def drill_rollback(environment, level, notes):
    # They return by themselves with the next measurement; this is only faster.
    states = environment.alarms()
    for alarm in notes["alarms"]:
        if states.get(alarm["name"], {}).get("state") == "ALARM":
            environment.change("cloudwatch set-alarm-state", alarm["region"], alarm_name=alarm["name"], state_value="OK", state_reason="End of the chaos experiment")


EXPERIMENTS = [
    Experiment(
        name="alarm-drill", title="An alarm is raised without a fault", targets=("critical", "warning"), minutes=3, runbook="monitoring",
        hypothesis=f"One message for this region and one for {GLOBAL} arrived everywhere: e-mail, Telegram, and for critical ones of production the on-call service",
        prepare=drill_prepare, inject=drill_inject, done=drill_sent, rollback=drill_rollback,
    ),
]
