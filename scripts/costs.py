"""Monthly costs of every environment from the public price list of AWS (on demand, without tax).

Sizes come from config/environments/, currency and AI models from config/, assumptions about traffic from the table ASSUMPTIONS below.
Amounts are written in the currency of config/money.tfvars.
Nothing is sent to AWS except the download of public files; no account is needed.

    python3 scripts/costs.py            writes claude/costs-calculated.md
"""
import concurrent.futures
import csv
import datetime
import pathlib
import re
import urllib.request

import hcl2

import locations

ROOT = pathlib.Path(__file__).resolve().parent.parent
URL = "https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/{service}/current/{region}/index.csv"
HOURS = 730
CELLS = [*locations.open_accounts(), "development", "testing"]  # only locations that serve customers
SERVICES = ["AmazonECS", "AmazonRDS", "AmazonMSK", "AmazonElastiCache", "AmazonVPC", "AWSELB",
            "AmazonEC2", "AWSCertificateManager", "AmazonGrafana", "awskms", "AWSSecretsManager"]
INTERFACE_ENDPOINTS = {True: 16, False: 5}  # all_private_endpoints in stacks/cell/foundation.tf

# Volumes per month. Change them to your own numbers and run the script again.
ASSUMPTIONS = {
    "start": {"visits": 100_000, "requests_per_visit": 40, "delivery_gb": 500, "nat_gb": 100,
              "media_gb": 500, "logs_gb": 30, "vpn_hours": 15 * 8 * 21,
              "ai_requests": 10_000, "samples_million": 500, "grafana_users": 10, "scale": 1.0},
    "busy": {"visits": 1_000_000, "requests_per_visit": 40, "delivery_gb": 5_000, "nat_gb": 300,
                   "media_gb": 1_000, "logs_gb": 100, "vpn_hours": 30 * 8 * 21,
                   "ai_requests": 100_000, "samples_million": 2_000, "grafana_users": 15, "scale": 1.3},
    "other": {"visits": 0, "requests_per_visit": 0, "delivery_gb": 20, "nat_gb": 50,
              "media_gb": 50, "logs_gb": 10, "vpn_hours": 15 * 8 * 21,
              "ai_requests": 5_000, "samples_million": 200, "grafana_users": 5, "scale": 1.0},
}
AI_TOKENS = {"input": 3_000, "output": 400}  # per request
# Dollars per million tokens (input, output) with processing in the area, price list of 2026-12.
# A new model in config/ai-models.tfvars needs its price here.
AI_PRICES = {"anthropic.claude-sonnet-4-6": (3.30, 16.50), "anthropic.claude-haiku-4-5-20251001-v1:0": (1.10, 5.50)}
# Prices of global services, checked by hand on 2026-12-29 or from memory; see claude/costs.md.
CLOUDFRONT_GB = {"production-eu": 0.085, "production-us": 0.085, "production-au": 0.114,
                 "development": 0.109, "testing": 0.085}
FIXED = {"waf": 5 * 3 + 12, "waf_per_million": 0.60, "cloudfront_per_million": 1.00, "s3_gb": 0.025,
         "logs_gb": 0.57, "metrics_and_alarms": {"start": 100, "busy": 150, "other": 50},
         "security_services": {"start": 100, "busy": 200, "other": 50}, "backup_gb": 0.10}


def load(name):
    with open(ROOT / "config" / "environments" / name) as file:
        # This version of the reader wraps every value of a file in a list.
        return {key: value[0] for key, value in hcl2.load(file).items()}


def read_prices(task):
    """Only on-demand rows that are needed; the file of EC2 has several hundred megabytes."""
    region, service = task
    rows, header = {}, None
    wanted = ("BoxUsage", "EBS:VolumeUsage.gp3", "NatGateway-")
    with urllib.request.urlopen(URL.format(service=service, region=region), timeout=120) as response:
        for raw in response:
            line = raw.decode("utf-8", "replace")
            if header is None:
                if line.startswith('"SKU"'):
                    header = {name: index for index, name in enumerate(next(csv.reader([line])))}
                continue
            if '"OnDemand"' not in line or (service == "AmazonEC2" and not any(word in line for word in wanted)):
                continue
            row = next(csv.reader([line]))
            field = lambda name: row[header[name]] if name in header else ""
            price = float(field("PricePerUnit") or 0)
            # Rows for reserved servers also contain the word OnDemand, in another column.
            if price <= 0 or field("TermType") != "OnDemand":
                continue
            if service == "AmazonRDS" and field("Instance Type") and field("Database Engine") != "MariaDB":
                continue
            if service == "AmazonElastiCache" and field("Cache Engine") != "Valkey":
                continue
            usage = field("usageType")
            # Regions put a short code before the name, for example EU- or APS2-.
            usage = re.sub(r"^[A-Z]{2,4}[0-9]?-", "", usage)
            if service == "AWSELB" and field("operation") not in {"LoadBalancing:Application", "LoadBalancing:Network"}:
                continue
            key = f"{usage}|{field('Deployment Option')}" if service == "AmazonRDS" else usage
            # Rows with preinstalled programs cost more; the plain server is the cheapest.
            rows[key] = min(price, rows.get(key, price))
    return task, rows


def price(prices, region, service, *endings):
    rows = prices[(region, service)]
    for ending in endings:
        found = [value for key, value in rows.items() if key == ending]
        if found:
            return min(found)
    raise SystemExit(f"No price for {endings} of {service} in {region}")


def estimate(cell, kind, prices):
    account = load(f"{cell}/account.tfvars")
    region = account["region"]
    values = {**load(f"{'nonproduction' if kind == 'other' else 'production'}.tfvars"), **load(f"{cell}/cell.tfvars")}
    use = ASSUMPTIONS[kind]
    office = values.get("office_hours") is not None
    hours = 14 * 21.7 if office else HOURS
    p = lambda service, *endings: price(prices, region, service, *endings)
    cost = {}

    vcpu = sum(service["cpu"] / 1024 * service["min"] for service in values["services"].values())
    memory = sum(service["memory"] / 1024 * service["min"] for service in values["services"].values())
    cost["Containers (Fargate)"] = use["scale"] * hours * (
        vcpu * p("AmazonECS", "Fargate-ARM-vCPU-Hours:perCPU") + memory * p("AmazonECS", "Fargate-ARM-GB-Hours"))

    total = storage = backup = 0
    for name, database in values["databases"].items():
        if name == "reports" and kind != "other" and cell != locations.reports_account():
            continue
        usage = "Multi-AZUsage" if database["multi_az"] else "InstanceUsage"
        option = "Multi-AZ" if database["multi_az"] else "Single-AZ"
        total += hours * p("AmazonRDS", f"{usage}:{database['instance_class']}|{option}")
        total += database["replica_count"] * hours * p("AmazonRDS", f"InstanceUsage:{database['instance_class']}|Single-AZ")
        disk = "RDS:Multi-AZ-GP3-Storage|Multi-AZ" if database["multi_az"] else "RDS:GP3-Storage|Single-AZ"
        storage += database["storage_gb"] * p("AmazonRDS", disk)
        storage += database["replica_count"] * database["storage_gb"] * p("AmazonRDS", "RDS:GP3-Storage|Single-AZ")
        backup += database["storage_gb"]
    cost["MariaDB (RDS)"] = total + storage

    kafka = values["kafka"]
    cost["Kafka (MSK)"] = 3 * (HOURS * p("AmazonMSK", kafka["instance_type"].replace("kafka.", "Kafka."))
                               + kafka["storage_gb"] * p("AmazonMSK", "Kafka.Storage.GP2"))
    cache = values["cache"]
    cost["Cache (Valkey)"] = cache["nodes"] * HOURS * p("AmazonElastiCache", f"NodeUsage:{cache['node_type']}")

    house = values["clickhouse"]
    disk = p("AmazonEC2", "EBS:VolumeUsage.gp3")
    cost["ClickHouse (EC2)"] = (
        house["data_nodes"] * (HOURS * p("AmazonEC2", f"BoxUsage:{house['data_instance_type']}") + (house["data_storage_gb"] + 30) * disk)
        + 3 * (HOURS * p("AmazonEC2", f"BoxUsage:{house['keeper_instance_type']}") + 30 * disk))

    network = values["network"]
    gateways = 3 if network["nat_gateway_per_zone"] else 1
    endpoints = INTERFACE_ENDPOINTS[network["all_private_endpoints"]] + (1 if values.get("grafana_enabled", True) else 0)
    cost["Network inside AWS"] = (
        gateways * HOURS * (p("AmazonEC2", "NatGateway-Hours") + p("AmazonVPC", "PublicIPv4:InUseAddress"))
        + use["nat_gb"] * p("AmazonEC2", "NatGateway-Bytes")
        + endpoints * network["endpoint_zones"] * HOURS * p("AmazonVPC", "VpcEndpoint-Hours")
        + 3 * HOURS * p("AWSELB", "LoadBalancerUsage"))
    others = len(locations.open_accounts()) - 1
    if kind != "other" and others:  # one load balancer, and two addresses for each other location
        cost["Connection to other locations"] = HOURS * (p("AWSELB", "LoadBalancerUsage") + 2 * others * p("AmazonVPC", "VpcEndpoint-Hours"))
    cost["VPN"] = (values["vpn"]["zones"] * HOURS * p("AmazonVPC", "ClientVPN-EndpointHours")
                   + use["vpn_hours"] * p("AmazonVPC", "ClientVPN-ConnectionHours"))

    requests = use["visits"] * use["requests_per_visit"] / 1e6
    cost["Delivery to customers (CloudFront, WAF, media)"] = (
        use["delivery_gb"] * CLOUDFRONT_GB[cell] + requests * (FIXED["cloudfront_per_million"] + FIXED["waf_per_million"])
        + FIXED["waf"] + use["media_gb"] * FIXED["s3_gb"])
    cost["Certificates, keys, secrets"] = (
        p("AWSCertificateManager", "ShortLivedCertificatePrivateCA") + 6 * 1.0 + 30 * p("AWSSecretsManager", "AWSSecretsManager-Secrets"))
    grafana = 0
    if values.get("grafana_enabled", True):
        grafana = use["grafana_users"] * p("AmazonGrafana", "Grafana:EditorUser")
    cost["Monitoring and logs"] = (FIXED["metrics_and_alarms"][kind] + use["logs_gb"] * FIXED["logs_gb"]
                                   + use["samples_million"] * 0.09 + grafana)
    cost["Detection of attacks, record of changes"] = FIXED["security_services"][kind]
    cost["Backups"] = 3 * (backup + house["data_storage_gb"]) * FIXED["backup_gb"] if values["protected"] else 0
    ai = load("../ai-models.tfvars")["ai"]
    models = {**ai["models"], **ai["only"].get(cell, {})}
    if missing := set(models.values()) - set(AI_PRICES):
        raise SystemExit(f"Enter the price of {', '.join(sorted(missing))} in AI_PRICES")
    cost["AI models"] = sum(
        use["ai_requests"] / 2 * (AI_TOKENS["input"] * enter + AI_TOKENS["output"] * leave) / 1e6
        for enter, leave in (AI_PRICES[name] for name in models.values()))
    return cost


def main():
    regions = sorted({load(f"{cell}/account.tfvars")["region"] for cell in CELLS})
    tasks = [(region, service) for region in regions for service in SERVICES
             if not (service == "AmazonGrafana" and region == "ap-south-1")]
    with concurrent.futures.ProcessPoolExecutor(max_workers=8) as pool:
        prices = dict(pool.map(read_prices, tasks))
    production = [cell for cell in CELLS if cell.startswith("production")]
    others = [cell for cell in CELLS if cell not in production]
    columns = {f"{cell} {kind}": (cell, kind) for kind in ("start", "busy") for cell in production}
    columns |= {cell: (cell, "other") for cell in others}
    money = load("../money.tfvars")["money"]
    currency = money["unit"]["currency"]
    if money["aws"]["currency"] != "USD":
        raise SystemExit("The price list used here is in USD")
    results = {name: {part: value / money["aws"]["rate"] for part, value in estimate(cell, kind, prices).items()}
               for name, (cell, kind) in columns.items()}
    totals = {name: sum(result.values()) for name, result in results.items()}
    limits = {name: load("../budgets.tfvars")["budgets"]["monthly"][cell] * money["unit"]["amount"] for name, (cell, _) in columns.items()}
    total = {kind: sum(totals[name] for name, (_, column) in columns.items() if column in (kind, "other")) for kind in ("start", "busy")}

    lines = [
        "# Calculated costs", "",
        f"Written by `make costs` on {datetime.date.today()} from the public price list of AWS. Do not edit by hand.",
        "Explanation, assumptions and ways to save: [costs.md](costs.md).", "",
        f"{currency} per month, on demand, without tax, discounts and support plan.", ""]

    def table(names):
        lines.extend(["| Part | " + " | ".join(names) + " |", "|---|" + "---:|" * len(names)])
        for part in results[names[0]]:
            lines.append(f"| {part} | " + " | ".join(f"{results[name].get(part, 0):,.0f}" for name in names) + " |")
        lines.append("| **Total** | " + " | ".join(f"**{totals[name]:,.0f}**" for name in names) + " |")
        lines.append("| Limit that raises alarms | " + " | ".join(f"{limits[name]:,.0f}" for name in names) + " |")
        lines.append("")

    for title, kind in (("Production, quiet start", "start"), ("Production, busy month", "busy"), ("Development and testing", "other")):
        lines += [f"## {title}", ""]
        table([name for name, (_, column) in columns.items() if column == kind])
    lines += ["## Total", "",
              f"All {len(CELLS)} environments: **about {total['start']:,.0f} {currency} per month at the start**, about {total['busy']:,.0f} {currency} in a busy month.", "",
              "## Assumptions about use", "",
              "| Per month | Production cell, start | Production cell, busy | Development, testing |", "|---|---:|---:|---:|"]
    names = {"visits": "Visits", "requests_per_visit": "Requests per visit", "delivery_gb": "Data delivered to customers, GB",
             "nat_gb": "Outgoing data to foreign services, GB", "media_gb": "Stored media, GB", "logs_gb": "Technical logs, GB",
             "vpn_hours": "Hours of VPN connections", "ai_requests": "AI requests, half for each model",
             "samples_million": "Metric samples, million", "grafana_users": "Grafana users",
             "scale": "Average number of containers compared with the minimum"}
    for key, name in names.items():
        lines.append(f"| {name} | {ASSUMPTIONS['start'][key]:,} | {ASSUMPTIONS['busy'][key]:,} | {ASSUMPTIONS['other'][key]:,} |")
    lines += ["", f"An AI request has on average {AI_TOKENS['input']:,} tokens of input and {AI_TOKENS['output']:,} of output.", ""]
    (ROOT / "claude").mkdir(exist_ok=True)
    (ROOT / "claude" / "costs-calculated.md").write_text("\n".join(lines))
    print("\n".join(lines))


if __name__ == "__main__":
    main()
