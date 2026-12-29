# Infrastructure of a global ecommerce system

AWS infrastructure of a global ecommerce system as Terraform code: WordPress website, Laravel CRM with scheduler, mobile API, AI helpdesk with evaluation of two models, logging, Kafka and Grafana. It runs in three independent regions close to customers in Europe, North America and Australia.

> **State:** the configuration is complete and passes its checks with simulated AWS. It has never been deployed. Domain, account numbers and image digests are examples; `scripts/tf.sh` refuses to plan until they are replaced.

## Overview

```mermaid
flowchart TB
  customer((Customer)) --> router[Country router and DNS]
  partner((Payment gateways, banks)) -- webhooks --> cells
  router --> eu & us & au
  subgraph cells[Production, one AWS account each]
    eu[EU cell: Ireland]
    us[US cell: Virginia]
    au[AU cell: Sydney]
  end
  team((Team, L2 support)) -- VPN --> cells
  github[GitHub Actions] --> cells
  cells --> backup[(Backup account)]
  cells --> archive[(Archive of records)]
  security[Security account] -. watches .-> cells
```

One cell:

```mermaid
flowchart LR
  c((Customers)) --> cf[CloudFront, firewall, cache] --> wp[WordPress] & api[Mobile API]
  g((Gateways, banks)) --> cf --> hooks[Webhooks]
  t((Team)) --> vpn[VPN] --> crmweb[CRM] & wpadmin[WordPress admin] & graf[Grafana]
  wp & api & hooks --> crm[CRM API]
  sched[Scheduler] --> q[(Queue)] --> jobs[Jobs]
  crm --> rag[RAG and agent] --> ai[Two AI models]
  crm & crmweb & jobs --> db[(MariaDB)]
  crm & jobs & rag --> k[[Kafka]] --> log[Logging] --> ch[(ClickHouse)] --> graf
```

Details and more diagrams: [claude/architecture.md](claude/architecture.md).

## Documentation

| Document | Contents |
|---|---|
| [claude/architecture.md](claude/architecture.md) | Cells, services, scheduler, paths of data, availability |
| [claude/decisions.md](claude/decisions.md) | Decisions with reasons, open points |
| [claude/network-and-vpn.md](claude/network-and-vpn.md) | Public entries, DNS, IP addresses, firewalls, VPN |
| [claude/access-control.md](claude/access-control.md) | Who may reach what, for every component; emergency access |
| [claude/security.md](claude/security.md) | Encryption, detection, data, backups |
| [claude/costs.md](claude/costs.md) | Potential expenses, savings, protection against high bills |
| [claude/costs-calculated.md](claude/costs-calculated.md) | Calculated tables |
| [claude/performance.md](claude/performance.md) | Caching and closeness to customers |
| [claude/autoscaling.md](claude/autoscaling.md) | What grows, with which limits |
| [claude/monitoring.md](claude/monitoring.md) | Metrics, dashboards, alarms |
| [claude/ci-cd.md](claude/ci-cd.md) | GitHub workflows, releases, features by country |
| [claude/containers.md](claude/containers.md) | Podman, rules for images |
| [claude/runbooks.md](claude/runbooks.md) | What to do on an alarm |
| [CLAUDE.md](CLAUDE.md) | Requirements and rules of this repository |

## Checks on your computer

Needs Terraform (version in `.terraform-version`), Python, Node.js and `make`. No AWS account.

```bash
make setup
```

```bash
source .venv/bin/activate && make check
```

`make help` lists all commands.

## Setup

Expect several days: AWS has to approve quotas, and people have to decide names and rights. Costs begin with the first cell.

### 1. Prepare

1. Create the management account. Secure its root user with a hardware key.
2. In its region `eu-west-1` switch on IAM Identity Center, demand a second factor, and create your own user with administrator rights.
3. Enter domain, project name and the number of the management account in `environments/common.tfvars`. Replace e-mail addresses in `environments/`.
4. If this repository is copied elsewhere: enter its new numbers in `github_repository_subject` and `pushers`.

### 2. Organization

```bash
scripts/bootstrap.sh management
```

```bash
export TF_VAR_archive_ready=false
```

```bash
scripts/tf.sh management organization init && scripts/tf.sh management organization plan -out=first.tfplan
```

Read the plan, then apply it with `scripts/tf.sh management organization apply first.tfplan`. Enter its outputs: account numbers and groups in `common.tfvars`, `organization_id` in the files of `shared`, `log-archive` and `backup`. Add yourself to the group `break-glass`.

### 3. Other accounts

Switch on the region Melbourne (`ap-southeast-4`) under *Account → AWS Regions* in `management` (before step 2), `security` and `production-au`. Then, logged in to each account with `break-glass`:

```bash
scripts/bootstrap.sh log-archive
```

Repeat for `security`, `backup`, `shared`, `development`, `testing` and the production accounts. `TF_VAR_archive_ready=false` must still be set.

### 4. GitHub

Create the environments and variables: [claude/ci-cd.md](claude/ci-cd.md#settings-in-github). From now on all changes run through **Plan** and **Apply**.

### 5. Common parts

| Order | Account | Stack | Afterwards |
|---|---|---|---|
| 1 | `log-archive` | `log-archive` | – |
| 2 | all | `account` | Switches on the record of settings |
| 3 | `management` | `organization` | Switches on the record of actions |
| 4 | `security` | `security` | Confirm the e-mail of AWS |
| 5 | `shared` | `shared` | Enter `name_servers` at the registrar at once, wait until they work, then `ds_record`. The first run waits for the certificate until the name servers are active |
| 6 | `backup` | `backup` | – |

Then run **Platform images** and enter the printed digests in `releases.tfvars.json`.

### 6. First cell: development

1. Build the images of the applications ([claude/containers.md](claude/containers.md)) and enter their digests.
2. Create the VPN application and its metadata: [claude/network-and-vpn.md](claude/network-and-vpn.md#setting-it-up).
3. Check the AI models: `scripts/check-models.sh development`. Bedrock may ask once for the purpose of use.
4. **Plan** and **Apply** the stack `cell`. Services do not become healthy yet; the first run can therefore end with an error of the services and is repeated after step 6.
5. Fill the secrets `<project>-<cell>/external/*` in Secrets Manager.
6. Create the database users, logged in with `break-glass`, then run **Migrate** for each database:

   ```bash
   scripts/run-task.sh development db-bootstrap-crm
   ```

   Repeat with `db-bootstrap-wordpress` and `db-bootstrap-evaluation`.
7. Set `database_users_created = true` in `cell.tfvars`, **Plan**, **Apply**. This switches on the change of passwords.
8. Confirm the e-mails for alarms.
9. Not in development: from the VPN run `scripts/grafana.sh <account> apply` and enter the password of the ClickHouse user `grafana` once in the data source.

### 7. Testing, then production

Repeat step 6 for `testing`, then `production-au` as the smallest market, `production-us`, `production-eu`. Before customers arrive:

- [ ] Payment gateways and banks are in `allowed_egress_domains`; their webhooks arrive
- [ ] Quotas are sufficient for the highest number of containers and AI tokens
- [ ] Load test with the expected sales; costs compared with [claude/costs.md](claude/costs.md)
- [ ] One database restored, one emergency access and one return of a release rehearsed
- [ ] Retention of backups checked **within 3 days**, then the lock is final
- [ ] Every alarm reaches a person

After the first full month of costs, switch on the cost alarms that follow real spending: [claude/costs.md](claude/costs.md#flexible-alarms).

## Removing

`development` and `testing` can be destroyed after `prevent_destroy` in `modules/s3-bucket` is taken out for this purpose and the buckets are emptied. Production is protected against deletion on purpose, and locked backups and records stay until their time is over, with their costs.
