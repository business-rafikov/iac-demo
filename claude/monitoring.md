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
  amp & cw --> alarms[Alarms: e-mail, Telegram, on-call service]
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
| `location_requests_total` | `location` (asked), `result` (`ok`, `not_found`, `failed`) | `crm-api`, `crm-web`, `crm-worker` |
| `reports_last_received_timestamp_seconds` | `location` (sender) | `crm-jobs`, where the reporting database is |
| `ai_requests_total` | `model`, `result` | RAG, evaluation |
| `ai_tokens_total` | `model`, `direction` | the same |
| `ai_tokens_per_customer_hour` | – (no customer number) | RAG |
| `ai_evaluation_score` | `model`, `workflow` | Evaluation |

Records go to the logging service, which writes them to the table `logs.events` with at least `time`, `service`, `level` and `message`. Never put card data, passwords or full personal data into metrics, traces or records. The collector removes known private fields from traces, but cannot recognize all of them. 10 % of the traces are kept.

## Alarms

| Level | Receiver | Meaning |
|---|---|---|
| critical | On-call person and operations; Telegram; in production also the on-call service | Act now |
| warning | Operations; Telegram without sound | Act on the working day |
| business | Operations and business; Telegram without sound | Sales are affected |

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
| Other locations | 10 % of the questions fail, unusually many questions, no healthy container for answers |
| Reports | No totals of a location for 3 hours |
| Website, API | Not reachable from outside, or more than 1 % server errors |
| Common entry | `<domain>` not reachable, visitors not sent to their location, public names cannot be signed (DNSSEC) |
| Customer directory | Its upper limit refuses requests |
| MariaDB | CPU 65 / 85 %, connections 60 / 90 %, storage no longer grows and 5 % of its first size is left, little memory, slow reading, replica 30 s behind |
| Valkey, Kafka, ClickHouse | Memory, disk, unreachable parts |
| Scaling | A service stays at its maximum for 15 minutes |
| Overuse | Unusual requests, outgoing traffic or logs; quotas; costs |
| Backup | A failure, or no backup within a day |
| Access | Any emergency access; every login with `break-glass` (security alarm, also to the on-call service); many refused VPN logins |
| Attacks | Findings of GuardDuty and Security Hub |
| Code and AWS | The nightly comparison finds differences or fails (warning): [ci-cd.md](ci-cd.md#nightly-comparison-drift) |
| Telemetry | No metrics at all (production) |

Every alarm names its section in [runbooks.md](runbooks.md). The limits are starting values; adjust them after the first weeks, otherwise alarms are ignored.

Development and testing stop at night. "No metrics at all" is therefore not reported there, and alarms on the scheduler are raised only while other services report.

### Telling environments apart

Every alarm e-mail begins with its environment in the **sender name**:

| Sender name | Reaction |
|---|---|
| `PRODUCTION-EU critical alarm`, also `-US`, `-AU` | Act now |
| `SHARED critical alarm` | Act now: common entry, names or customer directory, all locations are affected |
| `DEVELOPMENT critical alarm`, `TESTING critical alarm` | On-call people may ignore it; the team looks at it on the next working day |
| `<ACCOUNT> cost alarm` | Finance and operations |
| `ALL ACCOUNTS drift alarm` | The team looks at it on the next working day; the text names the environments |
| `ALL ACCOUNTS security alarm` | **Never ignore,** also when it concerns development: an attacker may start there |

- **Mail filter for on-call people:** move messages whose sender name begins with `DEVELOPMENT` or `TESTING` into a folder without notification. The sender address is the same for all environments, so filter by name and not by address.
- **Alarms from application metrics** have the environment in the subject too, for example `DEVELOPMENT critical firing: SchedulerSilent crm-scheduler`. Alarms of CloudWatch have it in their name: `ecom-development-…` or `ecom-testing-…`, in production `ecom-eu-…`, `ecom-us-…`, `ecom-au-…`, and `ecom-shared-…` for common parts.
- **Telegram** has a separate group for development and testing, which on-call people can mute. Each message begins with the environment.
- **The on-call service** receives nothing from development and testing.

### Channels

| Alarm | E-mail | Telegram | On-call service |
|---|---|---|---|
| Critical, production and common parts (`SHARED`) | Yes | Group for production | **Yes: calls until somebody answers** |
| Critical, development and testing | Yes | Group for the others | No |
| Warning, business | Yes | Yes, without sound | No |
| Nightly comparison, all accounts | Yes | Group for production, without sound | No |
| Security | Yes | Group for production | Only findings of critical severity, from all accounts |
| Costs and quotas | Yes | No | No |

- **E-mail** always stays and contains the full text.
- **Telegram** is quick to read, but nobody notices when a message is not read. It never replaces the on-call service.
- **The on-call service** is PagerDuty. It notifies by app, call and SMS, repeats, and goes on to the next person without an answer. When an alarm ends, its incident is closed by itself, except security findings and direct access, which a person closes.
- **SMS is not sent from AWS.** AWS supports it, but the United Arab Emirates, India and the Philippines require a registered sender, and new accounts may spend only $1 a month until AWS raises the limit. The on-call service sends SMS itself; [its list of countries](https://support.pagerduty.com/main/docs/supported-countries) shows where this is reliable. The app should be the first way and a call the second.
- **The end of an alarm** is reported too, by e-mail and Telegram. Costs, quotas, security findings, direct access and the nightly comparison have no end message.
- **Switching a channel off:** `telegram = null` or `on_call = null` in `config/contacts.tfvars`, then **Apply** of the stacks `cell`, `shared` and `security`.

**What leaves AWS:** environment, level, name of the alarm, link to the runbook, and for security findings title and account number. Names of persons and the full text stay in the e-mail.

**How it works:** the module `alarm-channel` starts a small function for each channel. It runs outside our network, so it works when the network fails, and it cannot reach any server. If a channel refuses a message, Lambda tries twice more and an alarm goes out by the other ways.

The code is in `modules/alarm-channel/function/`, its tests in `scripts/test_alarm_channel.py`. `scripts/tf.sh` packs it before each run into a file that is the same on every computer, because **Plan** and **Apply** run on different machines. Therefore start Terraform only through `scripts/tf.sh`.

#### Setting up Telegram

1. Create a bot with `@BotFather` in Telegram. Switch off *Allow Groups?* after step 2.
2. Create two private groups, one for production and one for development and testing. Add the bot to both and write a message in each.
3. Read the numbers of the groups. The command asks for the token, so it does not stay in the history of the terminal:

   ```bash
   read -rs TOKEN; curl -s "https://api.telegram.org/bot$TOKEN/getUpdates" | jq '.result[].message.chat | {id, title}'
   ```

4. Enter the numbers in `config/contacts.tfvars` under `telegram`.
5. After **Apply**, store the token as plain text in Secrets Manager: `<project>-<cell>/alarms/telegram` in each cell, `<project>-shared/alarms/telegram` in the account `shared` and `<project>-security/alarms/telegram` in the account `security`.

Members of the groups see alarms of the infrastructure: remove people who leave the team.

#### Setting up the on-call service

1. In PagerDuty create a service with the integration *Events API v2*, a schedule of on-call people and rules for passing on an alarm that nobody answers.
2. With an account in the EU region, change the address under `on_call` in `config/contacts.tfvars`.
3. After **Apply**, store the integration key as plain text in `<project>-<cell>/alarms/on-call` in each production cell, in `<project>-shared/alarms/on-call` and in `<project>-security/alarms/on-call`.
4. Each on-call person installs the app, permits it to ring in silent mode, and enters a telephone number.

Until its secret is filled, a channel fails and reports this by e-mail.

#### Testing the channels

Logged in to the account, raise an alarm by hand. It ends by itself with the next measurement:

```bash
aws cloudwatch set-alarm-state --alarm-name <name of a critical alarm> --state-value ALARM --state-reason "Test"
```

Repeat it every month in production, after telling the on-call person.

### Receivers

All addresses are in one file, `config/contacts.tfvars`, and every stack reads it:

- `addresses`: each address once, by role (`operations`, `on-call`, `finance`, `business`, `security`);
- `alarms`: which roles receive critical, warning, business, cost and security alarms;
- `aws_accounts`: pattern for the addresses of the AWS accounts. Each account needs its own address; if your mail system does not know the form `aws+name@…`, enter `email` for single accounts in `config/environments/management/organization.tfvars`.

All environments share these receivers: a critical alarm of development also reaches the e-mail address `on-call`, marked as described above.

Unknown roles and alarms without a receiver are refused, and costs must reach at least two addresses. Use shared mailboxes instead of addresses of persons. A change takes effect with the next **Apply** of the stacks `account`, `cell`, `security` and `shared`. Changing the address of an existing AWS account may need a confirmation in the console.

AWS sends each address a confirmation; **without a click on it no alarm arrives**. Telegram and the on-call service are set in the same file: [Channels](#channels).

## How long data is kept

| Data | Production |
|---|---|
| Technical logs in CloudWatch | 90 days |
| ClickHouse | 90 days |
| Kafka | 7 days |
| Logs of load balancers | 90 days |
| Emergency sessions | 400 days |
| Record of actions in AWS | At least 1 year, locked |
