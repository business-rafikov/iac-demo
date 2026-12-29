# Security

Access: [access-control.md](access-control.md). Network: [network-and-vpn.md](network-and-vpn.md). This page contains the rest.

## Encryption

| Where | How |
|---|---|
| Customer to CloudFront | TLS 1.2 or newer |
| CloudFront to load balancer | TLS, private connection |
| Load balancer to container | HTTP inside the private network; health checks too |
| Between locations | TLS over a private connection, signed requests |
| Between services | TLS with certificates that live for days (ECS Service Connect) |
| To MariaDB, Valkey, Kafka, ClickHouse | TLS |
| Stored data, backups, logs, secrets | Encrypted; own keys for data, secrets, logs and alarms, changed every year |

The step from load balancer to container is not encrypted by us; it stays in the network of one cell and is open only for the group of the load balancer. If your card or bank rules demand encryption there too, the images need a certificate.

## Detection

- **GuardDuty** searches for attacks in all accounts and used regions, **Security Hub** for weak settings, **Access Analyzer** for resources open to outsiders. GuardDuty also watches the programs inside servers and containers; AWS adds its agent to every task, therefore the roles that start containers may read this one image of AWS.
- **CloudTrail** records all actions in all regions, **Config** all changes of settings, both in an account of their own.
- Important findings go to the receivers of security alarms in `config/contacts.tfvars`.

## Data

| Data | Place |
|---|---|
| Customers, orders, conversations | Cell of the customer, with backups in the same legal area |
| Home location of a customer | Customer directory, with a copy in every location: number or keyed hash of the e-mail address, no name or address |
| Totals for the central office | Ireland. No personal data; groups that are too small are combined |
| Questions to AI models | Processed in the area of the cell (`eu.`, `us.`, `au.`); development uses `global.` and must contain no real customer data |
| Card data | Only at the payment gateway |
| Technical logs in CloudWatch | Region of the cell |
| Record of actions in AWS | One archive for all accounts; contains names of staff, not customers |

A CRM may show single fields of a customer of another location after a recorded question. This is a transfer to another country and needs a legal check: [common-data.md](common-data.md#private-connection).

Development and testing never get copies of production data. Use invented data.

**AI.** The guardrail refuses harmful contents, known attempts to manipulate the model and certain personal data. A change of it becomes a new version, which the services use after the same **Apply**. This reduces risks and does not remove them. RAG can only read the CRM. Actions such as refunds belong into the CRM API with its own check of rights and, above an amount set by you, the approval of a person.

## Backups

| Copy | Kept | Can be deleted |
|---|---|---|
| Continuous backup of MariaDB | 35 days, any moment | with the database |
| Daily, own account | 35 days; monthly 1 year | not after the lock is final |
| Daily, second region | 35 days | the same |
| Daily, separate account | 35 days; monthly 1 year | the same |

**The lock becomes final 3 days after the first deployment of a production cell.** After that nobody, including AWS, can delete a backup before its time or remove the lock. Check retention and costs within these 3 days. Every Sunday one backup of each database is restored automatically as a test.

Copies into the separate account need a permission for the whole organization; the stack `organization` gives it.

Media, files and ClickHouse are part of the daily backup. Kafka and Valkey are not: their contents can be created again or are also in the databases.

## Checks

Every push is examined by Checkov, zizmor, actionlint, shellcheck and tests. Accepted exceptions are listed with their reasons in `.checkov.yaml`, or directly at the code (`checkov:skip`) where they concern a single place.

## What remains the task of the applications

Checking signatures of webhooks and refusing repetitions, login of customers, signature and reason of questions between locations, rights inside the CRM, masking for L2 support, requests to delete personal data in all stores (including ClickHouse, the search index and the customer directory), and safety of WordPress plugins. Updates of WordPress and plugins are releases of a new image: the running containers cannot change their own program.
