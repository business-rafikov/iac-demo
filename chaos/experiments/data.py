"""Databases, cache, Kafka and ClickHouse fail or change over; a backup is restored."""
import time

from core import AwsError, Experiment, Refused

DATABASES = ("crm", "wordpress", "evaluation")


def database(environment, identifier):
    return environment.read("rds describe-db-instances", db_instance_identifier=identifier)["DBInstances"][0]


# --- MariaDB: change-over in production, restart elsewhere ---


def restart_prepare(environment, name):
    found = database(environment, f"{environment.prefix}-{name}")
    if found["DBInstanceStatus"] != "available":
        raise Refused(f"The database is {found['DBInstanceStatus']}")
    return {"identifier": found["DBInstanceIdentifier"], "two": found["MultiAZ"], "zone": found["AvailabilityZone"], "time": time.time()}


def replica_prepare(environment, name):
    replicas = database(environment, f"{environment.prefix}-{name}").get("ReadReplicaDBInstanceIdentifiers")
    if not replicas:
        raise Refused(f"{name} has no replica in this environment")
    return {"identifier": replicas[0], "two": False, "zone": None, "time": time.time()}


def restart(environment, name, notes):
    options = {"force_failover": True} if notes["two"] else {}
    environment.change("rds reboot-db-instance", db_instance_identifier=notes["identifier"], **options)


def restarted(environment, name, notes):
    # The state changes only after some seconds: a minute must have passed.
    found = database(environment, notes["identifier"])
    return time.time() - notes["time"] > 60 and found["DBInstanceStatus"] == "available" and not (notes["two"] and found["AvailabilityZone"] == notes["zone"])


# --- Valkey ---


def cache(environment):
    return environment.read("elasticache describe-replication-groups", replication_group_id=environment.prefix)["ReplicationGroups"][0]


def cache_prepare(environment, target):
    found = cache(environment)
    if found["Status"] != "available":
        raise Refused(f"The cache is {found['Status']}")
    return {"two": found["AutomaticFailover"] == "enabled", "node": found["MemberClusters"][0], "time": time.time()}


def cache_inject(environment, target, notes):
    if notes["two"]:
        environment.change("elasticache test-failover", replication_group_id=environment.prefix, node_group_id="0001")
    else:
        print("  Only one server: sessions and waiting jobs of this environment are lost")
        environment.change("elasticache reboot-cache-cluster", cache_cluster_id=notes["node"], cache_node_ids_to_reboot=["0001"])


def cache_recovered(environment, target, notes):
    return time.time() - notes["time"] > 60 and cache(environment)["Status"] == "available"


# --- Kafka ---


def kafka(environment):
    for cluster in environment.read("kafka list-clusters-v2", cluster_name_filter=environment.prefix)["ClusterInfoList"]:
        if cluster["ClusterName"] == environment.prefix:
            return cluster
    raise Refused("Kafka was not found")


def kafka_prepare(environment, broker):
    found = kafka(environment)
    if found["State"] != "ACTIVE":
        raise Refused(f"Kafka is {found['State']}")
    return {"cluster": found["ClusterArn"], "time": time.time()}


def kafka_inject(environment, broker, notes):
    environment.change("kafka reboot-broker", cluster_arn=notes["cluster"], broker_ids=[broker])


def kafka_recovered(environment, broker, notes):
    return time.time() - notes["time"] > 60 and kafka(environment)["State"] == "ACTIVE"


# --- ClickHouse: own servers ---


def server_prepare(environment, name):
    found = environment.read("ec2 describe-instances", filters=[f"Name=tag:Name,Values={environment.prefix}-clickhouse-{name}", "Name=instance-state-name,Values=running"])
    servers = [server["InstanceId"] for group in found["Reservations"] for server in group["Instances"]]
    if len(servers) != 1:
        raise Refused(f"The ClickHouse server {name} does not exist here or does not run")
    return {"server": servers[0]}


def server_rollback(environment, name, notes):
    if server_state(environment, notes) == "stopping":
        environment.read("ec2 wait instance-stopped", instance_ids=[notes["server"]])
    environment.change("ec2 start-instances", instance_ids=[notes["server"]])


def server_state(environment, notes):
    return environment.read("ec2 describe-instances", instance_ids=[notes["server"]])["Reservations"][0]["Instances"][0]["State"]["Name"]


def server_recovered(environment, name, notes):
    states = environment.read("ec2 describe-instance-status", instance_ids=[notes["server"]])["InstanceStatuses"]
    return bool(states) and states[0]["InstanceStatus"]["Status"] == "ok"


# --- Backup: a second database from the backup, measured and deleted ---


def restore_prepare(environment, name):
    found = database(environment, f"{environment.prefix}-{name}")
    if not found.get("LatestRestorableTime"):
        raise Refused("There is no backup to restore yet")
    copy = f"{found['DBInstanceIdentifier']}-chaos"
    try:
        database(environment, copy)
    except AwsError as error:
        if "DBInstanceNotFound" not in str(error):
            raise
    else:
        raise Refused(f"{copy} exists already. Look at it and delete it first")
    return {"source": found["DBInstanceIdentifier"], "copy": copy, "class": found["DBInstanceClass"], "subnets": found["DBSubnetGroup"]["DBSubnetGroupName"],
            "groups": [group["VpcSecurityGroupId"] for group in found["VpcSecurityGroups"]], "parameters": found["DBParameterGroups"][0]["DBParameterGroupName"]}


def restore_inject(environment, name, notes):
    environment.change(
        "rds restore-db-instance-to-point-in-time", source_db_instance_identifier=notes["source"], target_db_instance_identifier=notes["copy"],
        use_latest_restorable_time=True, db_instance_class=notes["class"], db_subnet_group_name=notes["subnets"], vpc_security_group_ids=notes["groups"],
        db_parameter_group_name=notes["parameters"], no_multi_az=True, no_publicly_accessible=True, no_deletion_protection=True,
        tags=["Key=Chaos,Value=true", "Key=Backup,Value=none"])


def restored(environment, name, notes):
    return database(environment, notes["copy"])["DBInstanceStatus"] == "available"


def restore_rollback(environment, name, notes):
    try:
        found = database(environment, notes["copy"])
    except AwsError as error:
        if "DBInstanceNotFound" in str(error):
            return
        raise
    if {"Key": "Chaos", "Value": "true"} not in found.get("TagList", []):
        raise AwsError(f"{notes['copy']} has no mark of the chaos experiment and is not deleted")
    environment.change("rds delete-db-instance", db_instance_identifier=notes["copy"], skip_final_snapshot=True, delete_automated_backups=True)


def restore_gone(environment, name, notes):
    try:
        database(environment, notes["copy"])
    except AwsError as error:
        return "DBInstanceNotFound" in str(error)
    return False


EXPERIMENTS = [
    Experiment(
        name="database-failover", title="The main server of a database fails", targets=DATABASES, runbook="database",
        hypothesis="Services connected again by themselves; in production an interruption of at most 2 minutes",
        prepare=restart_prepare, inject=restart, recovered=restarted,
    ),
    Experiment(
        name="replica-restart", title="The replica of a database fails", targets=("crm",), runbook="database",
        hypothesis="The CRM did not notice it; RAG answered again afterwards", prepare=replica_prepare, inject=restart, recovered=restarted,
    ),
    Experiment(
        name="cache-failover", title="The main server of the cache fails", runbook="cache",
        hypothesis="In production customers stayed logged in and no job was lost", prepare=cache_prepare, inject=cache_inject, recovered=cache_recovered,
    ),
    Experiment(
        name="kafka-broker-restart", title="One Kafka server fails", targets=("1", "2", "3"), runbook="kafka", patience=60,
        hypothesis="Events were written all the time", prepare=kafka_prepare, inject=kafka_inject, recovered=kafka_recovered,
    ),
    Experiment(
        name="clickhouse-server-stopped", title="A ClickHouse server is gone", targets=("data-0", "data-1", "keeper-0", "keeper-1", "keeper-2"), minutes=10,
        hypothesis="In production Grafana still shows logs; events of the interruption arrive later from Kafka", runbook="clickhouse",
        prepare=server_prepare, inject=lambda environment, name, notes: environment.change("ec2 stop-instances", instance_ids=[notes["server"]]),
        rollback=server_rollback, recovered=server_recovered, alarms=lambda name: [f"clickhouse-{name}-down"],
    ),
    Experiment(
        name="backup-restore", title="A database is restored from its backup", targets=DATABASES, minutes=180, patience=60, runbook="backup",
        hypothesis="The backup can be restored. Enter the time until the rollback began in the table of claude/architecture.md, section Availability",
        prepare=restore_prepare, inject=restore_inject, done=restored, rollback=restore_rollback, recovered=restore_gone,
    ),
]
