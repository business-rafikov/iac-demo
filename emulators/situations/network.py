"""A data center or a part of the network is cut off.

The subnets get an empty network ACL, which stops all traffic at once, also of open
connections. Afterwards they get their old one back. Terraform sees no difference then."""
from core import Refused, Situation


def cut_prepare(environment, chosen):
    found = environment.read("ec2 describe-subnets", filters=[f"Name=tag:Name,Values={environment.prefix}-*"])["Subnets"]
    subnets = [subnet["SubnetId"] for subnet in found if chosen({tag["Key"]: tag["Value"] for tag in subnet["Tags"]})]
    if not subnets:
        raise Refused("No such part of the network")
    if own_acl(environment):
        raise Refused(f"The network ACL {environment.prefix}-emulation exists already: a part of the network may still be cut off")
    notes = {"network": found[0]["VpcId"], "subnets": {subnet: association["acl"] for subnet, association in associations(environment, found[0]["VpcId"], subnets).items()}}
    if set(notes["subnets"]) != set(subnets):
        raise Refused("The present network ACL of a subnet was not found")
    return notes


def associations(environment, network, subnets):
    found = environment.read("ec2 describe-network-acls", filters=[f"Name=vpc-id,Values={network}"])["NetworkAcls"]
    return {item["SubnetId"]: {"id": item["NetworkAclAssociationId"], "acl": item["NetworkAclId"]}
            for acl in found for item in acl["Associations"] if item["SubnetId"] in subnets}


def own_acl(environment):
    return [acl["NetworkAclId"] for acl in environment.read("ec2 describe-network-acls", filters=[f"Name=tag:Name,Values={environment.prefix}-emulation"])["NetworkAcls"]]


def cut(environment, target, notes):
    created = environment.change("ec2 create-network-acl", vpc_id=notes["network"],
                                 tag_specifications=[f"ResourceType=network-acl,Tags=[{{Key=Name,Value={environment.prefix}-emulation}}]"])
    empty = created["NetworkAcl"]["NetworkAclId"] if created else "<empty network ACL>"
    for association in associations(environment, notes["network"], notes["subnets"]).values():
        environment.change("ec2 replace-network-acl-association", association_id=association["id"], network_acl_id=empty)


def cut_end(environment, target, notes):
    for subnet, association in associations(environment, notes["network"], notes["subnets"]).items():
        if association["acl"] != notes["subnets"][subnet]:
            environment.change("ec2 replace-network-acl-association", association_id=association["id"], network_acl_id=notes["subnets"][subnet])
    for acl in own_acl(environment):
        environment.change("ec2 delete-network-acl", network_acl_id=acl)


def cut_recovered(environment, target, notes):
    return not own_acl(environment)


def zone(environment, number):
    return cut_prepare(environment, lambda tags: tags["Name"].endswith(f"-{number}"))


def part(environment, tier):
    return cut_prepare(environment, lambda tags: tags.get("Tier") == tier)


SITUATIONS = [
    Situation(
        name="internet-cut", title="No way out to payment gateways, banks and other foreign services", minutes=10, runbook="business",
        look="The website shows a clear message for payments; orders are finished later; no payment is booked twice",
        prepare=lambda environment, target: part(environment, "public"), begin=cut, end=cut_end, recovered=cut_recovered,
    ),
    Situation(
        name="analytics-cut", title="Kafka and ClickHouse cannot be reached", minutes=10, runbook="kafka",
        look="Sales went on; events and records of the interruption arrived afterwards",
        prepare=lambda environment, target: part(environment, "analytics"), begin=cut, end=cut_end, recovered=cut_recovered,
        alarms=lambda target: ["kafka-offline-partitions"],
    ),
    Situation(
        name="data-cut", title="No database and no cache can be reached", minutes=10, runbook="database",
        look="The website shows cached pages or a clear message; services recover without a restart by hand",
        prepare=lambda environment, target: part(environment, "data"), begin=cut, end=cut_end, recovered=cut_recovered,
    ),
    Situation(
        name="data-center-lost", title="A whole data center is cut off", targets=("1", "0", "2"), minutes=15, runbook="service", patience=60,
        look="In production customers noticed at most 2 minutes; containers started in the other data centers",
        prepare=zone, begin=cut, end=cut_end, recovered=cut_recovered,
    ),
]
