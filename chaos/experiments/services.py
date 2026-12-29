"""Containers fail, disappear or reach their upper limit."""
from core import Experiment, Refused

ALARMS = {  # patterns after the prefix; those of the website exist only in public environments
    "wordpress-web": ["website-unreachable", "website-5xx"],
    "mobile-api": ["api-unreachable", "api-5xx"],
}
SERVICES = ("wordpress-web", "wordpress-admin", "wordpress-webhooks", "crm-web", "crm-api", "crm-webhooks", "crm-worker",
            "crm-scheduler", "crm-jobs", "crm-locations", "mobile-api", "rag-agent", "evaluation", "logging", "otel-collector")
PAUSED = {"DynamicScalingInSuspended": True, "DynamicScalingOutSuspended": True, "ScheduledScalingSuspended": True}


# --- All containers of a service crash at the same moment ---


def crash_prepare(environment, name):
    if not environment.service(name)["runningCount"]:
        raise Refused(f"{name} has no containers")
    return {"tasks": environment.read("ecs list-tasks", cluster=environment.prefix, service_name=name)["taskArns"]}


def crash(environment, name, notes):
    for task in notes["tasks"]:
        environment.change("ecs stop-task", cluster=environment.prefix, task=task, reason="Chaos experiment: crash")


def crash_recovered(environment, name, notes):
    running = environment.read("ecs list-tasks", cluster=environment.prefix, service_name=name)["taskArns"]
    return not set(running) & set(notes["tasks"])


# --- Another number of containers, held there while autoscaling is paused ---


def hold_prepare(environment, name):
    service = environment.service(name)
    found = environment.read("application-autoscaling describe-scalable-targets", service_namespace="ecs",
                             resource_ids=[f"service/{environment.prefix}/{name}"])["ScalableTargets"]
    notes = {"count": service["desiredCount"]}
    if found:
        notes |= {"scaling": found[0].get("SuspendedState") or {key: False for key in PAUSED}, "max": found[0]["MaxCapacity"]}
    return notes


def scaling(environment, name, state):
    environment.change("application-autoscaling register-scalable-target", service_namespace="ecs",
                       resource_id=f"service/{environment.prefix}/{name}", scalable_dimension="ecs:service:DesiredCount", suspended_state=state)


def hold(environment, name, notes, count):
    if "scaling" in notes:
        scaling(environment, name, PAUSED)
    environment.change("ecs update-service", cluster=environment.prefix, service=name, desired_count=count)


def hold_rollback(environment, name, notes):
    environment.change("ecs update-service", cluster=environment.prefix, service=name, desired_count=notes["count"])
    if "scaling" in notes:
        scaling(environment, name, notes["scaling"])


def maximum_prepare(environment, name):
    notes = hold_prepare(environment, name)
    if "max" not in notes:
        raise Refused(f"{name} does not grow")
    return notes


EXPERIMENTS = [
    Experiment(
        name="service-crash", title="All containers of a service crash at once", targets=("crm-api", *[name for name in SERVICES if name != "crm-api"]),
        hypothesis="Customers saw at most a short error; no order or job was lost", runbook="service",
        prepare=crash_prepare, inject=crash, recovered=crash_recovered,
    ),
    Experiment(
        name="service-stopped", title="A service is gone and does not come back by itself", targets=SERVICES, minutes=15,
        hypothesis="The other services go on as far as possible. Alarms of Grafana arrive: SchedulerSilent for crm-scheduler; without otel-collector there are no new measurements",
        runbook="service", prepare=hold_prepare, inject=lambda environment, name, notes: hold(environment, name, notes, 0), rollback=hold_rollback,
        alarms=lambda name: ALARMS.get(name, []),
    ),
    Experiment(
        name="service-at-maximum", title="A service has reached its upper limit", targets=("crm-web", *[name for name in SERVICES if name not in ("crm-web", "crm-scheduler")]),
        hypothesis="The databases have enough connections for all containers", runbook="scaling", minutes=25,
        prepare=maximum_prepare, inject=lambda environment, name, notes: hold(environment, name, notes, notes["max"]), rollback=hold_rollback,
        alarms=lambda name: [f"{name}-at-maximum"],
    ),
]
