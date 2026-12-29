"""Checks chaos/ with the real program aws and moto, a simulated AWS on this computer.

Run it with: make simulate. Explained in claude/testing.md. No AWS account, no real login.
"""
import concurrent.futures
import contextlib
import io
import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.request

sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).resolve().parent.parent
PROGRAMS = pathlib.Path(sys.executable).parent  # of the environment .venv-simulation
ADDRESS = "http://127.0.0.1:5599"
NOBODY = "http://127.0.0.1:9"  # nothing answers there
# An invented login and only addresses of this computer: real AWS cannot be reached by mistake.
for name in [name for name in os.environ if name.startswith("AWS_")]:
    del os.environ[name]
os.environ |= {
    "PATH": f"{PROGRAMS}{os.pathsep}{os.environ['PATH']}", "AWS_ACCESS_KEY_ID": "test", "AWS_SECRET_ACCESS_KEY": "test", "AWS_CONFIG_FILE": os.devnull,
    "AWS_SHARED_CREDENTIALS_FILE": os.devnull, "AWS_MAX_ATTEMPTS": "1", "AWS_ENDPOINT_URL": NOBODY, "NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1",
}
sys.path.insert(0, str(ROOT / "chaos"))
import core  # noqa: E402
from experiments import ALL  # noqa: E402

# --- 1. Does the program aws accept every command? It checks names and forms before it
#        connects, so "could not connect" means: the command is correct.
output = subprocess.run([sys.executable, str(ROOT / "scripts/test_chaos.py")], env=os.environ | {"SHOW_COMMANDS": "1"}, capture_output=True, text=True)
if output.returncode:
    sys.exit(output.stdout + output.stderr)
commands = json.loads(next(line for line in output.stdout.splitlines() if line.startswith("{")))


def refused(command):
    error = subprocess.run(command, capture_output=True, text=True).stderr
    return None if "Could not connect to the endpoint" in error else f"{' '.join(command[:3])}: {error.strip()[-300:]}"


with concurrent.futures.ThreadPoolExecutor(4) as pool:
    problems = [problem for problem in pool.map(refused, commands.values()) if problem]
if problems:
    sys.exit("\n".join(problems))
print(f"The program aws accepts all {len(commands)} commands")

# --- 2. Is a part of the network cut off and brought back exactly? moto keeps a real network.
os.environ["AWS_ENDPOINT_URL"] = ADDRESS
server = subprocess.Popen([str(PROGRAMS / "moto_server"), "-p", ADDRESS.rsplit(":", 1)[1]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(60):
        try:
            urllib.request.build_opener(urllib.request.ProxyHandler({})).open(f"{ADDRESS}/moto-api/data.json", timeout=2).close()
            break
        except OSError:
            time.sleep(0.5)
    else:
        sys.exit("moto does not start")
    if server.poll() is not None:
        sys.exit("moto has ended: is another program using its port?")

    environment = core.Environment("testing")
    aws = environment.read
    network = aws("ec2 create-vpc", cidr_block="10.50.0.0/16")["Vpc"]["VpcId"]
    own = aws("ec2 create-network-acl", vpc_id=network)["NetworkAcl"]["NetworkAclId"]
    subnets = {}
    for number, (tier, zone) in enumerate((tier, zone) for tier in ("public", "app", "data", "analytics") for zone in range(3)):
        tags = f"ResourceType=subnet,Tags=[{{Key=Name,Value={environment.prefix}-{tier}-{zone}}},{{Key=Tier,Value={tier}}}]"
        subnets[f"{tier}-{zone}"] = aws("ec2 create-subnet", vpc_id=network, cidr_block=f"10.50.{number}.0/24", tag_specifications=[tags])["Subnet"]["SubnetId"]

    def picture():
        found = aws("ec2 describe-network-acls", filters=[f"Name=vpc-id,Values={network}"])["NetworkAcls"]
        return {item["SubnetId"]: (item["NetworkAclAssociationId"], item["NetworkAclId"]) for acl in found for item in acl["Associations"]}

    # The databases have an ACL of their own, as in modules/network.
    for zone in range(3):
        aws("ec2 replace-network-acl-association", association_id=picture()[subnets[f"data-{zone}"]][0], network_acl_id=own)
    before = {subnet: acl for subnet, (_, acl) in picture().items()}
    for name, target, wanted in (("data-center-lost", "1", "-1"), ("data-cut", None, "data-"), ("internet-cut", None, "public-"), ("analytics-cut", None, "analytics-")):
        experiment = ALL[name]
        notes = experiment.prepare(environment, target)
        with contextlib.redirect_stdout(io.StringIO()):
            core.remember(environment, experiment, target, notes, "test")
            experiment.inject(environment, target, notes)
        cut = {subnet for subnet, (_, acl) in picture().items() if acl != before[subnet]}
        assert cut == {subnet for part, subnet in subnets.items() if wanted in part}, f"{name} cuts off the wrong part"
        with contextlib.redirect_stdout(io.StringIO()):
            experiment.rollback(environment, target, core.remembered(environment)["notes"])
            core.forget(environment)
        assert {subnet: acl for subnet, (_, acl) in picture().items()} == before and experiment.recovered(environment, target, notes), f"{name} left something behind"
        assert core.remembered(environment) is None
        print(f"{name}: {len(cut)} subnets cut off and brought back")
finally:
    server.terminate()
    server.wait()
