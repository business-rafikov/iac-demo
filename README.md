# Demo IaC configuration for a global ecommerce system hosted in the cloud

## Overview

### Business

- Global ecommerce website.
- Suppliers are based in East Asia and Sub-Saharan Africa.
- The development team is based in Dubai (UAE) and Bengaluru (India).
- Sales primarily target Australia, New Zealand, the UK, the EU, the US and Canada.
- The L2 support team is based in the Philippines and Brazil.

### System

A cloud-based ecommerce system with several components:

- **Website:** legacy WordPress site. Its customizations fetch the product catalog and reports from the CRM and send it authentication flows, customer behavior, orders and reviews. Payments are accepted through integrated payment gateways. The catalog contains many images and videos.
- **CRM:** the backend system, implemented with Laravel, Vue and MariaDB. It exchanges data with several banking APIs in both directions. Thousands to tens of thousands of scheduled jobs per day run on separate servers, so they do not slow down the CRM.
- **Mobile app** for customers, distributed through Google Play and the App Store. It uses the backend REST APIs.
- **Backend API service** for the mobile app, implemented in Go. It accepts requests from the app and calls the CRM REST APIs.
- **RAG and AI agent service,** implemented in Python. It accepts requests from the mobile app and the website through the CRM and works with two AI models. It provides the L1 helpdesk and customer interaction workflows based on customer behavior. It may read the CRM database directly as well as through the CRM APIs.
- **Evaluation service** for AI systems. It determines which of the two AI models gives better helpdesk answers and customer workflows. It has its own database on a separate MariaDB server. Results are reviewed in a separate module of the CRM, which accesses this database directly.
- **Logging service,** written in Go. It accepts records from all components and writes them to a ClickHouse database.
- **Kafka** receives events from all components.
- **Grafana** shows data from ClickHouse and Kafka to the development team. The data science team fetches the same data through connectors.

The system runs in three independent regions close to customers: Ireland, Virginia and Sydney. All internal UIs and servers are protected by a VPN.

### How the components work together

![Customers, payment gateways and banks reach the website, the mobile API and the CRM through a firewall and cache; staff use a VPN; the CRM works with databases, the AI agent, the evaluation service and the other locations](claude/images/components.svg)

All components also report what they do:

![Components send events to Kafka, records to the logging service and measurements to monitoring; ClickHouse and Grafana show them, alarms go to people](claude/images/events.svg)

Every location contains all components and its own data:

![A country router sends visitors to Ireland, Virginia or Sydney; the CRMs can ask each other; the customer directory, catalog, reports, container images, DNS and backups are common](claude/images/locations.svg)

A customer who opens the shop in another location is found through the customer directory. The data stays at home:

![The CRM in Virginia looks in its own database, then in the customer directory, then asks the CRM in Ireland over a private connection](claude/images/customer-request.svg)

### This repository

It contains only the configuration of the cloud infrastructure for this system, as Terraform code for AWS. The components themselves are developed in other repositories.

**State:** ready for a first trial installation. It has passed automatic checks but has never been installed in a real cloud account.

The rest of this page has two parts: [for business users](#for-business-users) and [for technical staff](#for-technical-staff).

## For business users

### What it offers

- **Fast for customers in every market.** The system runs in three places: Ireland for Europe and the UK, Virginia for the US and Canada, Sydney for Australia and New Zealand. Images and videos are delivered from locations close to each customer.
- **A problem in one market does not stop the others.** Each of the three places works on its own.
- **One view of all markets.** The central office can see sales of all locations on one dashboard. It contains totals only, no customer data. The CRM has to be extended for this.
- **Gradual launches.** A new feature can be switched on for one country or a share of customers first, and switched off again without a new release.
- **Grows with sales.** Capacity is added automatically when more customers arrive, up to a set limit.
- **Protected.** Customers reach only the website, the mobile app service and media. Staff work through a protected connection (VPN). Card numbers are entered directly at the payment provider and never reach our servers; the payment form on the website has to support this.
- **Watched.** Alarms are raised when orders drop, payments do not match, a service fails or costs rise. They arrive by e-mail and Telegram; critical ones in production also call the on-call person.

### What it costs

Estimated cloud costs per month in US dollars, without tax:

| | Quiet start | Busy month |
|---|---:|---:|
| Each of the three markets | $4,300–4,900 | $6,500–7,200 |
| Development and testing together | about $1,900 | about $1,900 |
| **All environments** | **about $15,900** | **about $22,600** |

"Quiet start" assumes 100,000 visits per market and month, "busy" 1,000,000. The visits are assumptions and some prices are estimates. Shared accounts (backups, records, security) add about $50–300; support contracts, payment fees, the on-call service (paid per person) and staff are not included. Most of the cost is fixed, so starting with one market is the largest saving. Cost alarms warn in several steps; sales are never stopped because of costs. Details and ways to save: [claude/costs.md](claude/costs.md).

### What to know before relying on it

- **Availability of 99.99 % is a goal, not a guarantee.** It means at most about 4 minutes of failure per month. The cloud provider itself promises less for some parts.
- **If a whole region is lost,** its market would be down for several hours, and up to one day of data could be lost.
- **Support staff outside the customer's region** should see personal data only masked. This has to be built into the CRM.

### What the business has to decide

- Which markets start first
- Monthly cost limits, and who receives cost and sales alarms
- Which payment providers and banks are connected
- Whether support in the Philippines and Brazil may see personal data of customers (legal check)
- Whether data of a customer may be shown in another location, for example of an EU customer in the US (legal check)
- Expected visits, sales campaigns and helpdesk questions, so that size and costs can be calculated

All decisions so far, with reasons: [claude/decisions.md](claude/decisions.md).

## For technical staff

Domain, account numbers, GitHub repositories and image digests are examples; `scripts/tf.sh` refuses to plan until they are replaced.

### How it is built

- **Production:** three cells (`eu`, `us`, `au`), each with all components in its own AWS account and region. DNS and a country router lead every customer to the nearest cell.
- **Development and testing:** two smaller environments with the same components, each in its own account. Development has no Grafana.
- **Containers:** all services run on ECS Fargate; images are built with Podman. ClickHouse runs on own servers with rootless Podman.
- **Data:** MariaDB on RDS, Kafka on MSK, Valkey for cache and queues, S3 for media. The AI models run in Amazon Bedrock.
- **Public entries:** only the website, mobile API, media and webhooks of payment gateways and banks, behind CloudFront with a firewall and request limits. Webhooks have services of their own.
- **CI/CD:** GitHub Actions checks every change. A person reads the planned changes and starts the deployment to each account.
- **Supporting accounts:** backups, records of all actions, attack detection, and shared parts such as DNS and container images.

Details: [claude/architecture.md](claude/architecture.md).

### Documentation

| Document | Contents |
|---|---|
| [claude/architecture.md](claude/architecture.md) | Cells, services, scheduler, paths of data, availability |
| [claude/locations.md](claude/locations.md) | One or three locations with one command, moving customers between them |
| [claude/common-data.md](claude/common-data.md) | Common reports, customer directory, private connection between locations, tasks of the CRM |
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
| [claude/testing.md](claude/testing.md) | Tests with a simulated AWS, also by hand |
| [claude/chaos-engineering.md](claude/chaos-engineering.md) | Chaos engineering: injecting faults on purpose, before production starts |
| [CLAUDE.md](CLAUDE.md) | Requirements and rules of this repository |

### Checks on your computer

Needs Terraform (version in `.terraform-version`), Python, Node.js and `make`. No AWS account.

```bash
make setup
```

```bash
source .venv/bin/activate && make check
```

`make help` lists all commands.

### Setup

Expect several days: AWS has to approve quotas, and people have to decide names and rights. Costs begin with the first cell.

#### 1. Prepare

1. Create the management account. Secure its root user with a hardware key.
2. In its region `eu-west-1` switch on IAM Identity Center, demand a second factor, and create your own user with administrator rights.
3. Enter domain, project name and the number of the management account in `config/common.tfvars`. Enter all e-mail addresses and the Telegram groups in `config/contacts.tfvars`; they are needed nowhere else. If your budgets are not in US dollars, set currency and rate in `config/money.tfvars`: [claude/costs.md](claude/costs.md#units-and-currency).
4. Enter your GitHub repository under `github` in `config/common.tfvars`. AWS accepts only workflows of exactly this repository, recognized by names and permanent numbers. Show the numbers of owner and repository:

   ```bash
   gh api repos/<owner>/<repository> --jq '.owner.id, .id'
   ```

5. Create the repositories of the applications and enter their names and numbers in `config/repositories.tfvars`. They belong to the same GitHub owner.

6. Start with one location instead of three? Decide now: `scripts/locations.py single eu --with-development`. It is much cheaper; read first what a later return means for customers: [claude/locations.md](claude/locations.md).

#### 2. Organization

```bash
scripts/bootstrap.sh management
```

```bash
export TF_VAR_archive_ready=false
```

```bash
scripts/tf.sh management organization init && scripts/tf.sh management organization plan -out=first.tfplan
```

Read the plan, then apply it with `scripts/tf.sh management organization apply first.tfplan`. Enter its outputs: account numbers, groups and `organization_id` in `config/common.tfvars`. Add yourself to the group `break-glass`.

#### 3. Other accounts

Switch on the region Melbourne (`ap-southeast-4`) under *Account → AWS Regions* in `management` (before step 2), `security` and `production-au`. Then, logged in to each account with `break-glass`:

```bash
scripts/bootstrap.sh log-archive
```

Repeat for `security`, `backup`, `shared`, `development`, `testing` and the production accounts. `TF_VAR_archive_ready=false` must still be set.

#### 4. GitHub

Create the environments and variables: [claude/ci-cd.md](claude/ci-cd.md#settings-in-github). From now on all changes run through **Plan** and **Apply**.

#### 5. Common parts

| Order | Account | Stack | Afterwards |
|---|---|---|---|
| 1 | `log-archive` | `log-archive` | – |
| 2 | all | `account` | Switches on the record of settings |
| 3 | `management` | `organization` | Switches on the record of actions |
| 4 | `security` | `security` | Confirm the e-mail of AWS |
| 5 | `shared` | `shared` | Enter `name_servers` at the registrar at once, wait until they work, then `ds_record`. The first run waits for the certificate until the name servers are active. Confirm the e-mails for alarms and fill the secrets `<project>-shared/alarms/*`: [claude/monitoring.md](claude/monitoring.md#channels) |
| 6 | `backup` | `backup` | – |

Before the plan of step 4, logged in to `security` with `break-glass`, take over what AWS has already switched on there by itself. Otherwise the first **Apply** stops because Security Hub exists already:

```bash
scripts/adopt-detection.sh
```

Then run **Platform images** and enter the printed versions for `development` with **Release** ([claude/ci-cd.md](claude/ci-cd.md#release-of-an-application)).

#### 6. First cell: development

1. Build the images of the applications ([claude/containers.md](claude/containers.md)) and enter their versions with **Release**.
2. Create the VPN application and its metadata: [claude/network-and-vpn.md](claude/network-and-vpn.md#setting-it-up).
3. Check the AI models: `scripts/check-models.sh development`. Bedrock may ask once for the purpose of use.
4. **Plan** and **Apply** the stack `cell`. Services do not become healthy yet; the first run can therefore end with an error of the services and is repeated after step 6.
5. Fill the secrets `<project>-<cell>/external/*` in Secrets Manager.
6. Create the database users, logged in with `break-glass`, then run **Migrate** for each database:

   ```bash
   scripts/run-task.sh development db-bootstrap-crm
   ```

   Repeat with `db-bootstrap-wordpress` and `db-bootstrap-evaluation`, and with `db-bootstrap-reports` in development, testing and the production cell `reports_cell` of `config/cells.tfvars`.
7. Set `database_users_created = true` in `cell.tfvars`, **Plan**, **Apply**. This switches on the change of passwords.
8. Confirm the e-mails for alarms. Set up Telegram and, for production, the on-call service, then test them: [claude/monitoring.md](claude/monitoring.md#channels).
9. Not in development: from the VPN run `scripts/grafana.sh <account> apply` and enter the password of the ClickHouse user `grafana` once in the data source.

#### 7. Testing, then production

Repeat step 6 for `testing`, then `production-au` as the smallest market, `production-us`, `production-eu`. With [one location](claude/locations.md) build only its account. Before customers arrive:

- [ ] Payment gateways and banks are in `config/domains.tfvars`; their webhooks arrive
- [ ] Quotas are sufficient for the highest number of containers and AI tokens
- [ ] Load test with the expected sales; costs compared with [claude/costs.md](claude/costs.md)
- [ ] One login with `break-glass` raised an alarm: [claude/chaos-engineering.md](claude/chaos-engineering.md#not-covered-by-a-script)
- [ ] Chaos experiments passed in testing, then in this account, and the account removed from `config/chaos.tfvars` again: [claude/chaos-engineering.md](claude/chaos-engineering.md)
- [ ] Retention of backups checked **within 3 days**, then the lock is final
- [ ] With several locations: private connection switched on after the legal check: [claude/common-data.md](claude/common-data.md#switching-it-on)
- [ ] Every alarm reaches a person

After the first full month of costs, switch on the cost alarms that follow real spending: [claude/costs.md](claude/costs.md#flexible-alarms).

### Removing

`development` and `testing` can be destroyed after `prevent_destroy` in `modules/s3-bucket` is taken out for this purpose and the buckets are emptied. Production is protected against deletion on purpose, and locked backups and records stay until their time is over, with their costs.
