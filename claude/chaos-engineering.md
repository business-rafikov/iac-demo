# Chaos engineering

The scripts in `chaos/` inject faults into a real environment on purpose, measure how long the recovery takes, and roll everything back. They answer three questions before customers depend on the answer: does the system repair itself, does the alarm reach a person, does the [runbook](runbooks.md) help?

This is usual practice. Usual order: development, then testing, then each production account **before its launch**, because only production has a second database server, a second cache server and three data centers with their own way to the internet. Afterwards hold a game day in testing every three months and after large changes.

## Terms

| Term | Meaning here |
|---|---|
| Experiment | One fault, for example `service-crash`, with its hypothesis and its rollback |
| Fault injection | The change that causes the fault |
| Target | The part that is hit, for example the service `crm-api` |
| Steady state | Normal operation: all services have their containers, no release is running, no alarm is raised |
| Hypothesis | What should be true during and after the fault, for example "no order was lost" |
| Blast radius | What an experiment can reach at most: `config/chaos.tfvars` and the protection below |
| Rollback | Undoing the fault. It always runs, also after an error |
| Dry run | Shows the changes without making them |
| Game day | An agreed day on which the team runs experiments together and practices the runbooks |

## Use

Needs Python 3.11 or newer, the AWS program `aws` and a login to the account with the right `chaos`.

```bash
chaos/chaos.py list
```

```bash
chaos/chaos.py run testing service-crash crm-api --dry-run
```

```bash
chaos/chaos.py run testing service-crash crm-api
```

`--minutes` sets how long the fault lasts. `all testing` runs all experiments with their first target, which takes several hours and suits a game day.

**Stop an experiment:** `Ctrl+C`, or from any other computer:

```bash
chaos/chaos.py stop testing
```

Each run writes a report into `chaos/reports/` with the times, the alarms and the hypothesis that a person has to check. Reports are not stored in Git.

## Experiments

| Name | Fault | Hypothesis |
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
| `backup-restore` | A database is restored into a second one, measured, and the copy deleted | The backup works. The measured time goes into the table in [architecture.md](architecture.md#availability) |
| `internet-cut` | Payment gateways, banks and all other foreign services are unreachable | A clear message for customers, no payment twice |
| `analytics-cut` | Kafka and ClickHouse are unreachable | Sales go on, events arrive later |
| `data-cut` | No database and no cache can be reached | Cached pages or a clear message, recovery without help |
| `data-center-lost` | One data center is cut off | In production at most 2 minutes |

A run has **passed** when all expected CloudWatch alarms were raised and the steady state returns in time. Alarms on metrics of the applications (`SchedulerSilent`, `TelemetryMissing` and others) come from Prometheus; the script cannot see them, so the report asks a person to check them.

An experiment that does not fit an environment is refused or left out, for example `replica-restart` in testing.

## Blast radius

- **Only permitted environments.** `config/chaos.tfvars` lists them. The scripts refuse all others, and AWS gives the right `chaos` only there: [access-control.md](access-control.md#people).
- **Only the right account.** The number of the account you are logged in to is compared with `config/common.tfvars`.
- **Only from the steady state.** Refused while an alarm is raised, a release is running or the environment sleeps. `--despite-alarms` permits the first case only.
- **Only one at a time, confirmed** by typing the name of the environment.
- **The rollback is prepared first.** The old state is written to the Systems Manager parameter `/<project>-<cell>/chaos` before the first change. The rollback also runs after an error or `Ctrl+C`. If the computer or the login fails, `stop` finishes it.
- **Nothing is deleted** except what the script created itself: the copy of a database, a network rule and a container version, each recognized by its mark.
- **No difference for Terraform** remains. Do not run **Apply** during an experiment.

### Before the launch of a production account

1. Add the account to `config/chaos.tfvars`, **Plan** and **Apply** the stack `organization`.
2. Hold a game day. Tell the team and the on-call person before.
3. **Remove the account again and apply** before the first customers arrive.

## Not covered by a script

| Fault | How to rehearse it |
|---|---|
| Loss of a whole region | By hand every six months: [runbooks.md](runbooks.md#backup) |
| Many real customers | Load test with a tool such as k6 and real paths of customers. The applications decide the result |
| An AI model fails | Enter an invalid model name in development: [architecture.md](architecture.md#changing-an-ai-model) |
| Payments differ, webhooks are refused, jobs fail | In the applications, with test accounts of the gateways and banks |
| Full disks | Not on purpose: storage grows and cannot shrink, so the costs would stay |
| VPN or company login fails | Log in with `break-glass` once and check that the alarm arrives, in the AWS portal and on the command line. **Do this right after the setup:** AWS does not document all fields of this event, so the filter in `stacks/organization/main.tf` could not be proved without a real login |
| Costs rise suddenly | A low limit in `config/budgets.tfvars` in development for one day |

AWS offers the paid *Fault Injection Service* (FIS) for the same purpose. It is not used, because it does not know our alarms, runbooks and releases; it can be added for tests of whole data centers.

## What is tested without AWS

`scripts/test_chaos.py` runs every experiment with every target against a small simulated environment and is part of `make check`. It checks that everything returns to its first state, also after an error in the middle, and that the right `chaos` contains exactly the actions used. The commands were also checked with the real program `aws` and moto, a simulated AWS: [testing.md](testing.md). **The scripts have never run in a real AWS account.** Start in development, with `--dry-run` first.
