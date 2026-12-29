"""A release that does not start must return to the old version by itself."""
from core import AwsError, Experiment, Refused

# What a new version takes over from the old one.
KEPT = ("family", "taskRoleArn", "executionRoleArn", "networkMode", "containerDefinitions", "volumes", "placementConstraints",
        "requiresCompatibilities", "cpu", "memory", "runtimePlatform", "ephemeralStorage")
MARK = "/chaos-broken-release"


def prepare(environment, name):
    service = environment.service(name)
    if not service["desiredCount"]:
        raise Refused(f"{name} has no containers")
    return {"version": service["taskDefinition"]}


def inject(environment, name, notes):
    old = environment.read("ecs describe-task-definition", task_definition=notes["version"])["taskDefinition"]
    new = {key: old[key] for key in KEPT if key in old}
    new["containerDefinitions"] = [{**container, "entryPoint": [MARK], "command": []} for container in new["containerDefinitions"]]
    created = environment.change("ecs register-task-definition", cli_input_json=new)
    version = created["taskDefinition"]["taskDefinitionArn"] if created else "<broken version>"
    environment.change("ecs update-service", cluster=environment.prefix, service=name, task_definition=version)


def returned(environment, name, notes):
    service = environment.service(name)
    return service["taskDefinition"] == notes["version"] and len(service["deployments"]) == 1


def rollback(environment, name, notes):
    if environment.service(name)["taskDefinition"] != notes["version"]:
        print("  The service did not return by itself; it is returned now")
        environment.change("ecs update-service", cluster=environment.prefix, service=name, task_definition=notes["version"])
    # Remove the broken version, recognized by its impossible start command.
    family = f"{environment.prefix}-{name}"
    for version in environment.read("ecs list-task-definitions", family_prefix=family, status="ACTIVE")["taskDefinitionArns"]:
        definition = environment.read("ecs describe-task-definition", task_definition=version)["taskDefinition"]
        if any(container.get("entryPoint") == [MARK] for container in definition["containerDefinitions"]):
            try:
                environment.change("ecs deregister-task-definition", task_definition=version)
            except AwsError as error:
                print(f"  The broken version stays in the list, which does no harm: {error}")


EXPERIMENTS = [
    Experiment(
        name="broken-release", title="A new version does not start", targets=("crm-worker", "crm-jobs", "crm-web", "crm-api", "rag-agent", "logging"),
        hypothesis="The old version worked all the time, and the service returned to it without help", runbook="service", minutes=45,
        prepare=prepare, inject=inject, done=returned, rollback=rollback, recovered=returned,
    ),
]
