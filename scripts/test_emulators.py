"""Tests emulators/ against a small simulated AWS: every situation has to end where it began,
also after an error or Ctrl+C, and must use only rights of the permission set "emulation"."""
import builtins
import contextlib
import copy
import io
import json
import os
import pathlib
import re
import signal
import sys
import tempfile

sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "emulators"))
import core  # noqa: E402
import emulate  # noqa: E402
from situations import ALL, security, services  # noqa: E402

PREFIX, NUMBER = f"{core.value('project', 'common.tfvars')}-testing", "222222222222"
CHANGES = set()  # actions used by all situations
COMMANDS = {}  # one example of each command, for a check with the real program aws


class Cloud:
    """Keeps the state of one environment. Time runs only when a script waits."""

    def __init__(self):
        self.time, self.later, self.fail, self.interrupt = 0.0, [], None, None
        self.parameter = None
        self.services = {name: {"serviceName": name, "status": "ACTIVE", "desiredCount": 1, "runningCount": 1, "taskDefinition": f"{PREFIX}-{name}:1", "deployments": [{}]}
                         for name in services.SERVICES}
        self.tasks = {name: [f"{name}/1"] for name in services.SERVICES}
        self.toolbox = []
        self.scaling = {name: {"MaxCapacity": 2} for name in services.SERVICES if name != "crm-scheduler"}
        self.versions = {f"{PREFIX}-{name}:1": {"family": f"{PREFIX}-{name}", "containerDefinitions": [{"name": name, "command": ["run"]}], "status": "ACTIVE"} for name in services.SERVICES}
        self.databases = {f"{PREFIX}-{name}": self.database(f"{PREFIX}-{name}") for name in ("crm", "wordpress", "evaluation")}
        self.databases[f"{PREFIX}-crm"] |= {"MultiAZ": True, "ReadReplicaDBInstanceIdentifiers": [f"{PREFIX}-crm-replica-0"]}
        self.databases[f"{PREFIX}-crm-replica-0"] = self.database(f"{PREFIX}-crm-replica-0")
        self.cache, self.kafka, self.server = "available", "ACTIVE", "running"
        self.subnets = {f"{tier}-{zone}": f"acl-{'data' if tier == 'data' else 'default'}" for tier in ("public", "app", "data", "analytics") for zone in range(3)}
        self.own_acl = False
        alarm = {"StateValue": "OK", "AlarmActions": [f"arn:aws:sns:eu-west-1:1:{PREFIX}-critical"]}
        self.alarms = {"eu-west-1": {f"{PREFIX}-{name}": dict(alarm) for name in ("clickhouse-data-0-down", "kafka-offline-partitions", "crm-web-at-maximum")},
                       "us-east-1": {f"{PREFIX}-{name}": dict(alarm, AlarmActions=[f"arn:aws:sns:us-east-1:1:{PREFIX}-critical-global"]) for name in ("website-5xx", "website-unreachable")}}
        self.alarms["eu-west-1"][f"{PREFIX}-cpu"] = {"StateValue": "OK", "AlarmActions": [f"arn:aws:sns:eu-west-1:1:{PREFIX}-warning"]}
        self.history = []

    @staticmethod
    def database(name):
        return {"DBInstanceIdentifier": name, "DBInstanceStatus": "available", "MultiAZ": False, "AvailabilityZone": "a", "LatestRestorableTime": "now", "DBInstanceClass": "db.t4g.small",
                "DBSubnetGroup": {"DBSubnetGroupName": PREFIX}, "VpcSecurityGroups": [{"VpcSecurityGroupId": "sg-1"}], "DBParameterGroups": [{"DBParameterGroupName": PREFIX}], "TagList": []}

    def picture(self):
        """Everything that has to be the same afterwards. A new main server may be in another zone."""
        parts = copy.deepcopy({name: getattr(self, name) for name in ("parameter", "services", "toolbox", "scaling", "databases", "cache", "kafka", "server", "subnets", "own_acl")})
        for database in parts["databases"].values():
            database.pop("AvailabilityZone")
        for target in parts["scaling"].values():
            if not any(target.get("SuspendedState", {}).values()):
                target.pop("SuspendedState", None)
        parts["versions"] = {name for name, version in self.versions.items() if version["status"] == "ACTIVE"}
        parts["alarms"] = {name for region in self.alarms.values() for name, alarm in region.items() if alarm["StateValue"] == "ALARM"}
        return parts

    def after(self, seconds, action):
        self.later.append((self.time + seconds, action))

    def sleep(self, seconds):
        self.time += seconds
        due = [action for moment, action in self.later if moment <= self.time]
        self.later = [entry for entry in self.later if entry[0] > self.time]
        for action in due:
            action()
        # What the alarms would see.
        for name in ("website-unreachable", "website-5xx"):
            self.set_alarm(name, self.services["wordpress-web"]["runningCount"] == 0)
        self.set_alarm("clickhouse-data-0-down", self.server != "running")
        self.set_alarm("crm-web-at-maximum", self.services["crm-web"]["runningCount"] == 2)
        self.set_alarm("kafka-offline-partitions", self.subnets["analytics-0"] == "acl-empty")
        if self.interrupt and self.time >= self.interrupt:
            self.interrupt = None
            raise KeyboardInterrupt

    def set_alarm(self, name, on):
        for region in self.alarms.values():
            if f"{PREFIX}-{name}" in region:
                region[f"{PREFIX}-{name}"]["StateValue"] = "ALARM" if on else "OK"

    def __call__(self, command):
        words, options, current = command[1:3], {}, None
        if command[3] == "instance-stopped":
            self.server = "stopped"
            return {}
        for word in command[3:]:
            if word.startswith("--"):
                current = options.setdefault(word[2:].replace("-", "_"), [])
            else:
                current.append(word)
        name = f"{words[0]} {words[1]}"
        COMMANDS.setdefault(name, command)
        verb = words[1].split("-")[0]
        if verb not in ("describe", "list", "get"):
            CHANGES.add(f"{words[0]}:{''.join(part.capitalize() for part in words[1].split('-'))}")
            if self.fail and self.fail[0] == name:
                self.fail[1] -= 1
                if not self.fail[1]:
                    self.fail = None
                    raise core.AwsError("Emulated refusal")
        one = {key: content[0] if len(content) == 1 else content for key, content in options.items()}
        return getattr(self, name.replace("-", "_").replace(" ", "__"))(one) or {}

    # --- Answers. Two underscores separate service and operation.

    def sts__get_caller_identity(self, o):
        return {"Account": NUMBER, "Arn": "arn:aws:sts::1:assumed-role/emulation/tester"}

    def ssm__put_parameter(self, o):
        if self.parameter:
            raise core.AwsError("ParameterAlreadyExists")
        assert len(o["value"]) < 4096, "notes are longer than a parameter permits"
        self.parameter = o["value"]

    def ssm__get_parameter(self, o):
        if not self.parameter:
            raise core.AwsError("ParameterNotFound")
        return {"Parameter": {"Value": self.parameter}}

    def ssm__delete_parameter(self, o):
        self.parameter = None

    def ecs__list_services(self, o):
        return {"serviceArns": list(self.services)}

    def ecs__describe_services(self, o):
        names = o["services"] if isinstance(o["services"], list) else [o["services"]]
        assert len(names) <= 10
        return {"services": [copy.deepcopy(self.services[name]) for name in names]}

    def ecs__list_tasks(self, o):
        return {"taskArns": list(self.toolbox if "family" in o else self.tasks[o["service_name"]])}

    def ecs__stop_task(self, o):
        assert "Emulat" in o["reason"] or "emulation" in o["reason"]
        if o["task"] in self.toolbox:
            self.toolbox.remove(o["task"])
            return
        name = o["task"].split("/")[0]
        self.tasks[name].remove(o["task"])
        self.services[name]["runningCount"] -= 1
        self.after(45, lambda: (self.tasks[name].append(f"{name}/2"), self.services[name].update(runningCount=self.services[name]["desiredCount"])))

    def ecs__update_service(self, o):
        service = self.services[o["service"]]
        if "desired_count" in o:
            service["desiredCount"] = int(o["desired_count"])
            self.after(30, lambda: service.update(runningCount=service["desiredCount"]))
        if "task_definition" in o:
            old = service["taskDefinition"]
            service.update(taskDefinition=o["task_definition"], deployments=[{}, {}])
            self.after(300, lambda: service.update(taskDefinition=old if o["task_definition"].endswith(":2") else o["task_definition"], deployments=[{}]))

    def ecs__describe_task_definition(self, o):
        return {"taskDefinition": self.versions[o["task_definition"]]}

    def ecs__register_task_definition(self, o):
        new = json.loads(o["cli_input_json"])
        assert "status" not in new and new["containerDefinitions"][0]["entryPoint"]
        name = f"{new['family']}:2"
        self.versions[name] = new | {"status": "ACTIVE"}
        return {"taskDefinition": {"taskDefinitionArn": name}}

    def ecs__list_task_definitions(self, o):
        return {"taskDefinitionArns": [name for name, version in self.versions.items() if version["family"] == o["family_prefix"] and version["status"] == "ACTIVE"]}

    def ecs__deregister_task_definition(self, o):
        assert o["task_definition"].endswith(":2"), "a real version would be removed"
        self.versions[o["task_definition"]]["status"] = "INACTIVE"

    def application_autoscaling__describe_scalable_targets(self, o):
        name = o["resource_ids"].split("/")[-1]
        return {"ScalableTargets": [copy.deepcopy(self.scaling[name])] if name in self.scaling else []}

    def application_autoscaling__register_scalable_target(self, o):
        self.scaling[o["resource_id"].split("/")[-1]]["SuspendedState"] = json.loads(o["suspended_state"])

    def cloudwatch__describe_alarms(self, o):
        return {"MetricAlarms": [{"AlarmName": name, **alarm} for name, alarm in self.alarms.get(o["region"], {}).items() if name.startswith(o["alarm_name_prefix"])]}

    def cloudwatch__set_alarm_state(self, o):
        self.alarms[o["region"]][o["alarm_name"]]["StateValue"] = o["state_value"]
        self.history.append(o["alarm_name"])

    def cloudwatch__describe_alarm_history(self, o):
        return {"AlarmHistoryItems": [{"HistorySummary": "Successfully executed action x"} for name in self.history if name == o["alarm_name"]]}

    def guardduty__list_detectors(self, o):
        return {"DetectorIds": ["d"]}

    def guardduty__create_sample_findings(self, o):
        pass

    def rds__describe_db_instances(self, o):
        if o["db_instance_identifier"] not in self.databases:
            raise core.AwsError("DBInstanceNotFound")
        return {"DBInstances": [copy.deepcopy(self.databases[o["db_instance_identifier"]])]}

    def rds__reboot_db_instance(self, o):
        database = self.databases[o["db_instance_identifier"]]
        assert ("force_failover" in o) == database["MultiAZ"]
        self.after(10, lambda: database.update(DBInstanceStatus="rebooting"))
        self.after(100, lambda: database.update(DBInstanceStatus="available", AvailabilityZone="b" if database["MultiAZ"] else "a"))

    def rds__restore_db_instance_to_point_in_time(self, o):
        name = o["target_db_instance_identifier"]
        self.databases[name] = self.database(name) | {"DBInstanceStatus": "creating", "TagList": [{"Key": "Emulation", "Value": "true"}]}
        self.after(1500, lambda: self.databases[name].update(DBInstanceStatus="available"))

    def rds__delete_db_instance(self, o):
        assert o["db_instance_identifier"].endswith("-emulation"), "a real database would be deleted"
        self.after(200, lambda: self.databases.pop(o["db_instance_identifier"]))

    def elasticache__describe_replication_groups(self, o):
        return {"ReplicationGroups": [{"Status": self.cache, "AutomaticFailover": "disabled" if self.single else "enabled", "MemberClusters": [f"{PREFIX}-001"]}]}

    single = False

    def elasticache__test_failover(self, o):
        self.cache = "modifying"
        self.after(120, lambda: setattr(self, "cache", "available"))

    elasticache__reboot_cache_cluster = elasticache__test_failover

    def kafka__list_clusters_v2(self, o):
        return {"ClusterInfoList": [{"ClusterName": PREFIX, "ClusterArn": "arn:kafka", "State": self.kafka}]}

    def kafka__reboot_broker(self, o):
        self.kafka = "REBOOTING_BROKER"
        self.after(600, lambda: setattr(self, "kafka", "ACTIVE"))

    def ec2__describe_instances(self, o):
        return {"Reservations": [{"Instances": [{"InstanceId": "i-1", "State": {"Name": self.server}}]}]}

    def ec2__stop_instances(self, o):
        self.server = "stopping"
        self.after(60, lambda: setattr(self, "server", "stopped" if self.server == "stopping" else self.server))

    def ec2__start_instances(self, o):
        assert self.server == "stopped", "a server that is still stopping cannot be started"
        self.after(60, lambda: setattr(self, "server", "running"))

    def ec2__describe_instance_status(self, o):
        return {"InstanceStatuses": [{"InstanceStatus": {"Status": "ok"}}] if self.server == "running" else []}

    def ec2__describe_subnets(self, o):
        return {"Subnets": [{"SubnetId": name, "VpcId": "vpc", "Tags": [{"Key": "Name", "Value": f"{PREFIX}-{name}"}, {"Key": "Tier", "Value": name.split("-")[0]}]} for name in self.subnets]}

    def ec2__describe_network_acls(self, o):
        if "tag:Name" in o["filters"]:
            return {"NetworkAcls": [{"NetworkAclId": "acl-empty"}] if self.own_acl else []}
        acls = set(self.subnets.values())
        return {"NetworkAcls": [{"NetworkAclId": acl, "Associations": [{"SubnetId": name, "NetworkAclAssociationId": f"assoc-{name}", "NetworkAclId": acl}
                                                                       for name, used in self.subnets.items() if used == acl]} for acl in acls]}

    def ec2__create_network_acl(self, o):
        self.own_acl = True
        return {"NetworkAcl": {"NetworkAclId": "acl-empty"}}

    def ec2__replace_network_acl_association(self, o):
        self.subnets[o["association_id"].removeprefix("assoc-")] = o["network_acl_id"]

    def ec2__delete_network_acl(self, o):
        assert o["network_acl_id"] == "acl-empty" and "acl-empty" not in self.subnets.values()
        self.own_acl = False


def play(cloud, *arguments, typed="testing"):
    """Runs the program with the simulated AWS and returns its code and output."""
    core.run_aws = cloud
    core.time.sleep = cloud.sleep
    core.time.monotonic = lambda: cloud.time
    core.time.time = lambda: cloud.time
    security.answer = lambda address: 200 if cloud.time > 330 or not getattr(cloud, "flooded", 0) else 429
    core.Environment.script = lambda environment, *words: environment.trial or cloud.toolbox.append("toolbox/1")
    builtins.input = lambda text: typed
    output = io.StringIO()
    usual = signal.getsignal(signal.SIGTERM)
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
        code = emulate.main(list(arguments))
    signal.signal(signal.SIGTERM, usual)
    return code, output.getvalue()


real_value = core.value
core.value = lambda name, file: NUMBER if name in core.environments() else real_value(name, file)
real_answer = security.answer

with tempfile.TemporaryDirectory() as folder:
    core.REPORTS = pathlib.Path(folder)

    # Every situation with every target ends where it began, and the expected alarms are seen.
    for situation in ALL.values():
        for target in situation.targets or (None,):
            cloud = Cloud()
            before = cloud.picture()
            code, output = play(cloud, "run", "testing", situation.name, *([target] if target else []))
            assert code == 0, output
            assert cloud.picture() == before, f"{situation.name} {target} left something behind:\n{output}"

    # A trial run changes nothing.
    for situation in ALL.values():
        cloud = Cloud()
        CHANGES_BEFORE, before = set(CHANGES), cloud.picture()
        CHANGES.clear()
        code, output = play(cloud, "run", "testing", situation.name, "--trial")
        assert code == 0 and not CHANGES and cloud.picture() == before, output
        CHANGES |= CHANGES_BEFORE

    # Ctrl+C in the middle, and a refusal of AWS after half of the work.
    for name in ("service-stopped", "service-at-maximum", "broken-release", "clickhouse-server-stopped", "data-cut", "data-center-lost"):
        cloud = Cloud()
        before, cloud.interrupt = cloud.picture(), 30
        code, output = play(cloud, "run", "testing", name)
        assert code == 1 and "by hand" in output and cloud.picture() == before, output
    for name, step in (("data-center-lost", ["ec2 replace-network-acl-association", 3]), ("data-cut", ["ec2 create-network-acl", 1]),
                       ("service-stopped", ["ecs update-service", 1]), ("broken-release", ["ecs update-service", 1])):
        cloud = Cloud()
        before, cloud.fail = cloud.picture(), step
        code, output = play(cloud, "run", "testing", name)
        assert code == 1 and "AWS refused" in output and cloud.picture() == before, output

    # The computer dies or the login ends: the notes stay in AWS, and another person ends it.
    cloud = Cloud()
    before, cloud.fail = cloud.picture(), ["ecs update-service", 2]
    code, output = play(cloud, "run", "testing", "service-stopped")
    assert code == 1 and "stop testing" in output and cloud.parameter, output
    assert "Another situation is active" in play(cloud, "run", "testing", "cache-failover", "--despite-alarms")[1] or "alarms already" in output
    assert "service-stopped" in play(cloud, "status", "testing")[1]
    assert play(cloud, "stop", "testing")[0] == 0 and cloud.picture() == before

    # Refusals: production, wrong login, not confirmed, existing alarm, asleep, release running.
    cloud = Cloud()
    assert "not in config/emulators.tfvars" in play(cloud, "run", "production-eu", "service-crash", typed="production-eu")[1]
    assert "Not confirmed" in play(cloud, "run", "testing", "service-crash", typed="yes")[1]
    cloud.sts__get_caller_identity = lambda o: {"Account": "999999999999", "Arn": "a/b"}
    assert "logged in to account 999999999999" in play(cloud, "run", "testing", "service-crash")[1]
    cloud = Cloud()
    cloud.alarms["us-east-1"][f"{PREFIX}-website-5xx"]["StateValue"] = "ALARM"
    assert "alarms already" in play(cloud, "run", "testing", "service-crash")[1]
    assert play(cloud, "run", "testing", "service-crash", "--despite-alarms")[0] == 0
    cloud = Cloud()
    for service in cloud.services.values():
        service.update(runningCount=0, desiredCount=0)
    assert "sleeps" in play(cloud, "run", "testing", "service-crash")[1]
    cloud = Cloud()
    cloud.services["crm-api"]["deployments"] = [{}, {}]
    assert "release is running" in play(cloud, "run", "testing", "service-crash")[1]

    # A missing alarm and a missing recovery are failures.
    cloud = Cloud()
    cloud.set_alarm = lambda name, on: None
    code, output = play(cloud, "run", "testing", "clickhouse-server-stopped")
    assert code == 1 and "was not raised" in output
    cloud = Cloud()
    cloud.elasticache__test_failover = lambda o: setattr(cloud, "cache", "modifying")
    code, output = play(cloud, "run", "testing", "cache-failover")
    assert code == 1 and "Not recovered after 30 minutes" in output

    # Small environments: only one cache server. Then all situations in a row.
    cloud = Cloud()
    cloud.single = True
    assert play(cloud, "run", "testing", "cache-failover")[0] == 0
    cloud = Cloud()
    code, output = play(cloud, "all", "testing")
    assert code == 0 and output.count(": passed") == len(ALL), output

# The flood stops at the first refusal and never exceeds its limit.
sent = []
environment = core.Environment("testing")
with contextlib.redirect_stdout(io.StringIO()):
    security.answer = lambda address: sent.append(address) or (429 if len(sent) > 3000 else 200)
    security.flood_begin(environment, None, {"address": "https://example.com"})
    assert 3000 < len(sent) <= 3300
    sent.clear()
    security.answer = lambda address: sent.append(address) or 200
    security.flood_begin(environment, None, {"address": "https://example.com"})
    assert len(sent) == security.MOST

# The same names, limits and rights as in the configuration.
sizes = (ROOT / "config/environments/production.tfvars").read_text().split("services = {")[1].split("\n}")[0]
assert set(re.findall(r"^\s*([\w-]+)\s*=", sizes, re.M)) == set(services.SERVICES), "services differ from config/"
assert f"rate_limit           = optional(number, {security.LIMIT})" in (ROOT / "stacks/cell/variables.tf").read_text(), "limit of requests differs"
runbooks = (ROOT / "claude/runbooks.md").read_text().lower()
document = (ROOT / "claude/emulators.md").read_text()
for situation in ALL.values():
    assert f"\n## {situation.runbook.replace('-', ' ')}\n" in runbooks, f"no runbook {situation.runbook}"
    assert f"`{situation.name}`" in document, f"claude/emulators.md does not explain {situation.name}"
rights = (ROOT / "stacks/organization/people.tf").read_text().split('"aws_iam_policy_document" "emulation"')[1].split("\nresource ")[0]
permitted = {action.lower() for action in re.findall(r'"([\w-]+:\w+)"', rights)}
used = {action.lower() for action in CHANGES}
assert used <= permitted, f"rights are missing: {used - permitted}"
others = {"ecs:runtask", "iam:passrole", "iam:passedtoservice", "ec2:createtags", "ec2:createaction", "rds:addtagstoresource", "kms:creategrant",
          "kms:describekey", "kms:decrypt", "kms:generatedatakeywithoutplaintext", "kms:viaservice"}
assert permitted - used <= others, f"rights without use: {permitted - used - others}"

if os.environ.get("SHOW_COMMANDS"):
    print(json.dumps(COMMANDS))
print(f"All {len(ALL)} emulated situations end where they began")
