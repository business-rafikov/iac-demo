# Autoscaling

Everything that can grow also has an **upper limit**: protection against attacks, endless loops and bills.

## Services

| Service | Production min–max | Grows with |
|---|---|---|
| `wordpress-web` | 3–30 | CPU 60 %, memory 70 %, forecast |
| `mobile-api` | 3–20 | CPU, memory, forecast |
| `crm-api` | 3–20 | CPU, memory, forecast |
| `wordpress-webhooks`, `crm-webhooks` | 3–10 | CPU, memory |
| `crm-jobs` | 2–12 | CPU, memory, about 100 waiting jobs per container |
| `crm-worker` | 2–10 | CPU, memory, about 50 waiting jobs per container |
| `rag-agent` | 3–12 | CPU, memory |
| `logging` | 3–10 | CPU, memory |
| `crm-locations` | 2–4 | CPU, memory |
| `otel-collector` | 2–6 | CPU, memory |
| `crm-web` | 2–6 | CPU, memory |
| `wordpress-admin` | 2–4 | CPU, memory |
| `evaluation` | 1–2 | CPU, memory |
| `crm-scheduler` | exactly 1 | never: two would queue every job twice |

Current values: `config/environments/production.tfvars`, `config/environments/nonproduction.tfvars`. A service grows after 30 seconds of waiting between steps and shrinks after 5 minutes. The **forecast** learns the daily pattern from about two weeks of history and adds containers 5 minutes in advance.

Containers waiting for the AI model use little CPU. If `rag-agent` becomes slow at low CPU, raise its minimum.

**Metric for jobs.** The CRM writes the CloudWatch metric `BacklogPerTask` (namespace `<project>-<cell>`, dimension `Service` = `crm-jobs` or `crm-worker`) every minute: waiting jobs divided by running containers. Without it, both still grow with CPU and memory.

## Data

| Part | Grows by itself | Limit in production | By hand |
|---|---|---|---|
| MariaDB storage | yes | 1,000 / 400 / 200 GB, reports 200 GB | Size of the server, replicas |
| MariaDB connections | – | 600 per server | – |
| Kafka storage | yes, at 65 % | 1,000 GB per broker | Size of brokers |
| Valkey | no | – | Size or number of nodes; alarm at 85 % memory |
| ClickHouse | no | – | Volume and server size; alarm at 80 % of the disk; old data is deleted after 90 days |
| Customer directory | yes | `directory_limits`: 1,000 readings and 200 changes per second in each location | – |
| S3, CloudFront | yes | Budgets | – |
| AI models | yes | Quota of the account, limit per customer in the application, alarm at 80 % of the hourly tokens | – |

Storage of MariaDB and Kafka **cannot shrink**. Databases do not change their size by themselves: that would interrupt orders. Steps: [runbooks.md](runbooks.md#scaling).

**Connections limit growth.** 600 connections must be enough for all containers at their maximum. For the CRM these are up to 63 containers (`crm-*`) and 12 of RAG, so at most about 8 connections each. Set the limit in the application before raising the maximum number of containers.

## Before a sale

1. A week before: raise `min` of `wordpress-web`, `mobile-api` and `crm-api` in the `cell.tfvars` of the cell.
2. Check the quotas of the account, and the size of databases: enlarging takes a short interruption, do it earlier at night.
3. Release nothing on the day itself. Return the values afterwards.

## Development and testing

At most 1–3 containers. Services and databases stop outside working hours (development on weekdays 7:30–21:30 in Bengaluru, which includes working hours in Dubai).
