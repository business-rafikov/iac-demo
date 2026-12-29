# Monitoring and alarms

```mermaid
flowchart LR
  apps[Services] -- metrics, traces --> col[OpenTelemetry collector]
  apps -- records --> logsvc[Logging service]
  apps -- events --> kafka[[Kafka]]
  kafka --> logsvc --> ch[(ClickHouse)]
  col --> amp[(Prometheus)] --> graf[Grafana]
  col --> xray[(Traces: X-Ray)]
  aws[AWS services] --> cw[(CloudWatch)] --> graf
  ch --> graf
  amp & cw --> alarms[Alarms: e-mail, on-call]
  ds[Data science connectors] -- VPN --> kafka & ch
```

Grafana shows ClickHouse directly and Kafka in two ways: contents of topics through ClickHouse, where the logging service writes them, and load of the servers through CloudWatch. Development has no Grafana, because Managed Grafana was not in the price list for Mumbai; CloudWatch is available there.

## Contract with the applications

Alarms and dashboards work only if the applications report these names through OpenTelemetry (`OTEL_EXPORTER_OTLP_ENDPOINT` is set for each container).

| Metric | Labels | Reported by |
|---|---|---|
| `http_server_request_duration_seconds` | `http_response_status_code`, `service_name` | All that answer requests |
| `business_operations_total` | `operation` (`order`, `payment`, `login`, …), `result` (`ok`, `failed`) | WordPress, mobile API, CRM |
| `financial_mismatch_total` | – | CRM, comparison of payments |
| `webhook_received_total` | `provider`, `result` (`accepted`, …) | Webhook services |
| `scheduler_last_run_timestamp_seconds` | – | `crm-scheduler`, every minute |
| `jobs_processed_total` | `queue`, `result` | `crm-jobs`, `crm-worker` |
| `jobs_waiting`, `jobs_oldest_waiting_seconds` | `queue` | the same |
| `ai_requests_total` | `model`, `result` | RAG, evaluation |
| `ai_tokens_total` | `model`, `direction` | the same |
| `ai_tokens_per_customer_hour` | – (no customer number) | RAG |
| `ai_evaluation_score` | `model`, `workflow` | Evaluation |

Records go to the logging service, which writes them to the table `logs.events` with at least `time`, `service`, `level` and `message`. Never put card data, passwords or full personal data into metrics, traces or records. The collector removes known private fields from traces, but cannot recognize all of them. 10 % of the traces are kept.

## Alarms

| Level | Receiver | Meaning |
|---|---|---|
| critical | On-call person and operations | Act now |
| warning | Operations | Act on the working day |
| business | Operations and business | Sales are affected |

| Subject | Raised when |
|---|---|
| Permitted errors | The monthly amount for 99.99 % is used up 14 times too fast |
| Response time | 95 % slower than 0.5 s (warning), 2 s (critical) |
| Orders | Less than 30 % of the same time last week |
| Payments | Any difference between website, CRM and gateway |
| Business operations | More than 0.5 % (business) or 2 % (critical) fail |
| Webhooks | More than 10 refused in 15 minutes |
| Scheduler | Silent for 3 minutes, or not measured |
| Jobs | Oldest waits for 10 minutes, or 2 % fail |
| AI | 5 % fail, 80 % of the hourly tokens, one customer with 50 times the average |
| Website, API | Not reachable from outside, or more than 1 % server errors |
| MariaDB | CPU 65 / 85 %, connections 60 / 90 %, little storage or memory, slow reading, replica 30 s behind |
| Valkey, Kafka, ClickHouse | Memory, disk, unreachable parts |
| Scaling | A service stays at its maximum for 15 minutes |
| Overuse | Unusual requests, outgoing traffic or logs; quotas; costs |
| Backup | A failure, or no backup within a day |
| Access | Any emergency access; many refused VPN logins |
| Attacks | Findings of GuardDuty and Security Hub |
| Telemetry | No metrics at all |

Every alarm names its section in [runbooks.md](runbooks.md). The limits are starting values; adjust them after the first weeks, otherwise alarms are ignored.

### Telling environments apart

Every alarm e-mail begins with its environment in the **sender name**:

| Sender name | Reaction |
|---|---|
| `PRODUCTION-EU critical alarm`, also `-US`, `-AU` | Act now |
| `DEVELOPMENT critical alarm`, `TESTING critical alarm` | On-call people may ignore it; the team looks at it on the next working day |
| `<ACCOUNT> cost alarm` | Finance and operations |
| `ALL ACCOUNTS security alarm` | **Never ignore,** also when it concerns development: an attacker may start there |

- **Mail filter for on-call people:** move messages whose sender name begins with `DEVELOPMENT` or `TESTING` into a folder without notification. The sender address is the same for all environments, so filter by name and not by address.
- **Alarms from application metrics** have the environment in the subject too, for example `DEVELOPMENT critical: SchedulerSilent`. Alarms of CloudWatch have it in their name: `ecom-development-…` or `ecom-testing-…`, in production `ecom-eu-…`, `ecom-us-…`, `ecom-au-…`.
- **On-call services** connected by https do not see the sender name. Distinguish by the name of the topic in the message (`TopicArn`), which contains the same words.

### Receivers

All addresses are in one file, `environments/contacts.tfvars`, and every stack reads it:

- `addresses`: each address once, by role (`operations`, `on-call`, `finance`, `business`, `security`);
- `alarms`: which roles receive critical, warning, business, cost and security alarms;
- `aws_accounts`: pattern for the addresses of the AWS accounts. Each account needs its own address; if your mail system does not know the form `aws+name@…`, enter `email` for single accounts in `environments/management/organization.tfvars`.

Unknown roles and alarms without a receiver are refused, and costs must reach at least two addresses. Use shared mailboxes instead of addresses of persons. A change takes effect with the next **Apply** of the stacks `account`, `cell`, `security` and `shared`. Changing the address of an existing AWS account may need a confirmation in the console.

AWS sends each address a confirmation; **without a click on it no alarm arrives**. An on-call service such as PagerDuty is connected through its e-mail address.

## How long data is kept

| Data | Production |
|---|---|
| Technical logs in CloudWatch | 90 days |
| ClickHouse | 90 days |
| Kafka | 7 days |
| Logs of load balancers | 90 days |
| Emergency sessions | 400 days |
| Record of actions in AWS | At least 1 year, locked |
