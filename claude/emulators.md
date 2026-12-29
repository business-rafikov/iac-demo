# Emulated critical situations

The scripts in `emulators/` cause failures in a real environment on purpose, measure how long the recovery takes, and bring everything back. They answer three questions before customers depend on the answer: does the system repair itself, does the alarm reach a person, does the [runbook](runbooks.md) help?

This is usual practice, known as *game day* or *chaos engineering*. Usual order: development, then testing, then each production account **before its launch**, because only production has a second database server, a second cache server and three data centers with their own way to the internet. Afterwards repeat it in testing every three months and after large changes.

## Use

Needs Python 3.11 or newer, the AWS program `aws` and a login to the account with the right `emulation`.

```bash
emulators/emulate.py list
```

```bash
emulators/emulate.py run testing service-crash crm-api --trial
```

```bash
emulators/emulate.py run testing service-crash crm-api
```

`--trial` only shows the changes. `--minutes` sets how long a situation lasts. `all testing` goes through all situations with their first target, which takes several hours.

**End a situation:** `Ctrl+C`, or from any other computer:

```bash
emulators/emulate.py stop testing
```

Each run writes a report into `emulators/reports/` with the times, the alarms and a list of what a person has to check. Reports are not stored in Git.

## Situations

| Name | What happens | Expected |
|---|---|---|
| `alarm-drill` | An alarm is raised without a fault | Message in every channel |
| `service-crash` | All containers of a service crash at once | New containers within minutes |
| `service-stopped` | A service is gone and stays away | Alarm; the other services go on |
| `service-at-maximum` | A service grows to its upper limit | Alarm after 15 minutes, only in production |
| `broken-release` | A new version does not start | The old version works on and returns by itself |
| `attack-finding` | GuardDuty reports an example of an attack | Security alarm |
| `emergency-access` | Somebody starts the toolbox | Alarm with the name of the person |
| `request-flood` | One address sends too many requests | The firewall refuses it with 429 |
| `database-failover` | The main database server fails | In production the second one takes over within 2 minutes |
| `replica-restart` | The replica fails, only in production | The CRM does not notice it |
| `cache-failover` | The main cache server fails | In production the second one takes over. **Elsewhere sessions and waiting jobs are lost** |
| `kafka-broker-restart` | One of three Kafka servers fails | No event is lost |
| `clickhouse-server-stopped` | A ClickHouse server is gone | Alarm; in production logs stay readable |
| `backup-restore` | A database is restored into a second one, measured, and the copy deleted | The time for the table in [architecture.md](architecture.md#availability) |
| `internet-cut` | Payment gateways, banks and all other foreign services are unreachable | A clear message for customers, no payment twice |
| `analytics-cut` | Kafka and ClickHouse are unreachable | Sales go on, events arrive later |
| `data-cut` | No database and no cache can be reached | Cached pages or a clear message, recovery without help |
| `data-center-lost` | One data center is cut off | In production at most 2 minutes |

A run has **passed** when all expected CloudWatch alarms were raised, everything works again in time and no alarm remains. Alarms on metrics of the applications (`SchedulerSilent`, `TelemetryMissing` and others) come from Prometheus; the script cannot see them, so the report asks a person to check them.

A situation that does not exist in an environment is refused or left out, for example `replica-restart` in testing.

## Protection

- **Only permitted environments.** `config/emulators.tfvars` lists them. The scripts refuse all others, and AWS gives the right `emulation` only there: [access-control.md](access-control.md#people).
- **Only the right account.** The number of the account you are logged in to is compared with `config/common.tfvars`.
- **Not on top of a problem.** Refused while an alarm is raised, a release is running or the environment sleeps. `--despite-alarms` permits the first case only.
- **Only one at a time, confirmed** by typing the name of the environment.
- **The way back is stored first.** The old state is written to the Systems Manager parameter `/<project>-<cell>/emulation` before the first change. The way back also runs after an error or `Ctrl+C`. If the computer or the login fails, `stop` finishes it.
- **Nothing is deleted** except what the script created itself: the copy of a database, a network rule and a container version, each recognized by its mark.
- **No difference for Terraform** remains. Do not run **Apply** during a situation.

### Before the launch of a production account

1. Add the account to `config/emulators.tfvars`, **Plan** and **Apply** the stack `organization`.
2. Run the situations. Tell the team and the on-call person before.
3. **Remove the account again and apply** before the first customers arrive.

## Not covered by a script

| Situation | How to rehearse it |
|---|---|
| Loss of a whole region | By hand every six months: [runbooks.md](runbooks.md#backup) |
| Many real customers | Load test with a tool such as k6 and real paths of customers. The applications decide the result |
| An AI model fails | Enter an invalid model name in development: [architecture.md](architecture.md#changing-an-ai-model) |
| Payments differ, webhooks are refused, jobs fail | In the applications, with test accounts of the gateways and banks |
| Full disks | Not on purpose: storage grows and cannot shrink, so the costs would stay |
| VPN or company login fails | Log in with `break-glass` once and check that the alarm arrives |
| Costs rise suddenly | A low limit in `config/budgets.tfvars` in development for one day |

AWS offers the paid service *Fault Injection Service* for similar tests. It is not used, because it does not know our alarms, runbooks and releases; it can be added for tests of whole data centers.

## What is tested without AWS

`scripts/test_emulators.py` runs every situation with every target against a small simulated environment and is part of `make check`. It checks that everything returns to its first state, also after an error in the middle, and that the right `emulation` contains exactly the actions used. The commands were also checked with the real program `aws` and moto, a simulated AWS: [testing.md](testing.md). **The scripts have never run in a real AWS account.** Start in development, with `--trial` first.
