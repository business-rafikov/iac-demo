# Access control

Who may reach what, for every part of the infrastructure. Four rules apply everywhere:

1. **No permanent keys.** People log in through IAM Identity Center with a second factor, GitHub through OpenID Connect, services through roles. The organization forbids creating AWS users and access keys.
2. **Only what is needed.** Each service has its own role, database user and firewall group.
3. **Path and right are separate.** The VPN opens the path; the login gives the right. Both are necessary.
4. **Everything is recorded** in an account where nobody can delete it for a year.

## People

| Group | AWS accounts | Rights | Through VPN |
|---|---|---|---|
| `developers` | development | Everything except rights of people | CRM, WordPress, Grafana; in development also data stores |
| `developers` | testing, production | Structure and metrics, no customer data | CRM, WordPress, Grafana |
| `operations` | all | Read everything except customer data and secret values; dashboards | All tiers |
| `operations` | only accounts in `config/chaos.tfvars` | `chaos`: run chaos experiments, see below | – |
| `data-science` | workloads | Read Kafka topics; login of the ClickHouse reader | Kafka, ClickHouse, Grafana (view) |
| `support-l2` | none | None in AWS | CRM only |
| `emergency` | workloads | Read settings; enter servers and containers, read secrets and data only through the VPN; 1 hour | All tiers |
| `break-glass` | all | Administrator, 1 hour, two owners; each login raises a critical alarm | Works without VPN |
| `billing` | all | Costs | none |

Groups, rights and accounts are described in `stacks/organization/people.tf`. Who belongs to a group is decided in Identity Center or in the connected company directory, not in this repository. Sessions last 8 hours for daily work and 1 hour for emergency rights.

`emergency` should be empty or contain only the persons on call. Two people check the members of all groups every three months.

**`emergency` without the VPN** sees settings and metrics only. Sessions, prepared tasks, secrets, files, logs and entries of the customer directory are refused. AWS recognizes the VPN by the private connection to the service. Where there is none, the data stays closed also with the VPN: files in S3 everywhere, logs in development and testing. Read them in the toolbox, or use `break-glass`.

**`chaos`** can restart and stop parts of an environment for [chaos experiments](chaos-engineering.md). It cannot read secrets or customer data directly. But it may start containers with the roles of the services, which AWS cannot limit further, so somebody could misuse it to reach data. Therefore it exists only where there are no customers, and a production account is removed from the list before its launch.

**L2 support** in the Philippines and Brazil sees personal data masked by default. This is a rule for the CRM: it shows a full value only after a reason is entered, and sends the event `platform.audit` to Kafka. The infrastructure limits support to the CRM; the masking itself has to be implemented in the CRM.

## Every component

| Component | People | Programs | Login |
|---|---|---|---|
| Website, mobile API | Customers | – | Customer account |
| WordPress administration | Operations, developers | – | VPN + WordPress login |
| CRM | L2 support, team | – | VPN + CRM login with roles of the CRM |
| CRM for other locations | – | CRM of the other open locations, read only | AWS account + signed request |
| Customer directory | – | CRM: one entry at a time, only its location and time | AWS role of the location |
| CRM API | – | WordPress, mobile API, RAG | Firewall group + token of the application |
| Webhooks | – | Gateways, banks | Signature, checked by the application |
| Scheduler, jobs, worker, evaluation | – | Nobody can call them | – |
| MariaDB CRM | Emergency | CRM: read and write. RAG: read CRM, write own index | Own user and password each, TLS |
| MariaDB WordPress | Emergency | WordPress | Own user, TLS |
| MariaDB evaluation | Emergency | Evaluation: read and write. CRM module: read, add, change | Own user, TLS |
| MariaDB reports (one cell) | Emergency; central office through the CRM | CRM jobs: read and write. CRM: read | Own user, TLS |
| Exchange of reports | – | Each location adds only its own files; the location of the reporting database reads | AWS role |
| Valkey | Emergency | WordPress, CRM | Password, TLS |
| Kafka | Data science reads | Each service writes and reads only its topics | AWS role, TLS |
| ClickHouse | Data science and Grafana read | Logging service adds and reads | Own password, TLS |
| Grafana | Operations administer, developers edit, data science views | – | VPN + single sign-on |
| AI models | – | RAG, evaluation; only the two named models | AWS role |
| Media bucket | – | WordPress, CRM write; CloudFront reads | AWS role |
| Files bucket | – | CRM | AWS role |
| Secrets | Emergency through VPN; data science its own | Each service only its own | AWS role |
| Images | – | Each repository pushes only its images; cells read | GitHub identity, AWS role |
| Terraform state | – | Pipeline of the same account | GitHub identity |
| Backups | Operations see that they exist | AWS Backup | Nobody can delete them |
| Records of actions | Operations see that they exist | CloudTrail, Config | Nobody can change or delete them |
| Public DNS | – | Pipeline of a cell: Apply changes only names of this cell, Plan only reads | One AWS role for each |

The **central office** needs the VPN of the cell with the reporting database and a role in the CRM that shows only reports. Create a group for it when it is decided who belongs to it: name and number in `config/common.tfvars` and `stacks/organization/people.tf`, tier `access` under `vpn.group_tiers`. Until then only the groups above reach the CRM.

Developers and operations do **not** read customer data in production by default. Exact rules of programs: `stacks/cell/rights.tf` (AWS, Kafka) and `stacks/cell/data.tf` (databases).

### Users of databases

| User | Rights |
|---|---|
| `crm_app`, `wordpress_app`, `evaluation_app` | Read and change rows; cannot change tables |
| `crm_locations` | Read the CRM, for answers to other locations |
| `reports_load`, `reports_ui` | Read and change totals; only read them |
| `crm_migrate`, `wordpress_migrate`, `evaluation_migrate`, `reports_migrate` | Change tables; used only by the migration task |
| `rag_reader` | Read the CRM; uses the replica where there is one |
| `rag_index` | Own schema with the search index |
| `evaluation_ui` | Read, add and change evaluation results from the CRM |
| Main user | Created and rotated by RDS; used once to create the others |

`rag_reader` can read the whole CRM schema. Before production, decide which tables RAG really needs and reduce the right in `stacks/cell/data.tf`; it depends on the tables of the application.

## GitHub

| Role in each account | Workflow | Right |
|---|---|---|
| `plan` | Plan, Drift on `main` | Reads the configuration, not customer data or secret values. One exception: the password of Valkey, which Terraform needs for each plan. It is useless outside the private network |
| `apply` | Apply, in the GitHub environment of the account | Changes the infrastructure |
| `task` | Migrate, in the same environment | Starts the prepared migration tasks |
| `report`, only in `shared` | Drift on `main` | Sends the alarm of the nightly comparison, nothing else |
| `release`, only in `shared` | Release on `main` | Sees whether an image exists and what its scan found |

**Release** may also commit to `main` in this repository. It writes only the file with versions; the commit alone changes nothing in AWS.

AWS checks the numbers of owner and repository, the branch or environment, and the exact workflow file on `main`. The repository is set once in `common.github`: [ci-cd.md](ci-cd.md#which-repositories-may-log-in). A copy of the repository, another branch or a changed workflow gets nothing. Consequence: **whoever can push to `main` and start workflows can change production.** Keep this circle small, demand a second factor in GitHub, and see [ci-cd.md](ci-cd.md) for the approval by a second person.

## Secrets

| Kind | Where | Who sets it | Changed |
|---|---|---|---|
| Database users | Secrets Manager | Terraform creates a random value that is not kept in its state | Every 30 days, except `rag_reader` where it uses a replica |
| Main users of databases | Secrets Manager | RDS | By RDS |
| Valkey, ClickHouse | Secrets Manager | Terraform, not in the state | By hand: raise `password_version` |
| Keys between locations | Secrets Manager `<project>-<cell>/external/locations`, the same in all open locations | A person | Signatures when somebody who knows them leaves; the hash key only with new entries in the directory |
| Payment gateways, banks, application keys | Secrets Manager `<project>-<cell>/external/*` | A person, after the first deployment | By rule of the partner |
| Token of the Telegram bot, key of the on-call service | Secrets Manager `<project>-<cell>/alarms/*`, `<project>-shared/alarms/*` and `<project>-security/alarms/*` | A person, after the first deployment | When somebody who knows it leaves |
| ClickHouse password in Grafana | Grafana | A person, once | With the ClickHouse password |

After a rotation, services read the new value when they start. The application has to read the secret again after a refused login, or be restarted.

## Emergency access

Direct access to servers and containers exists for extreme cases, when dashboards and logs are not enough.

```mermaid
flowchart LR
  p[Person in group emergency] --> v[VPN] --> l[Login for 1 hour]
  l --> s[Server: recorded session]
  l --> t[Toolbox with clients for all data stores]
  l --> c[Container, after a release that permits it]
  s & t & c --> a[Alarm at once]
  s & t & c --> r[Record for 400 days]
```

| Target | How |
|---|---|
| ClickHouse servers | `aws ssm start-session --target <server>`. No SSH, no open port |
| Databases, cache, Kafka, ClickHouse | `scripts/run-task.sh <account> toolbox` starts a container with clients and prints the command to enter it. It ends after 1 hour |
| Containers of a service | Add its name to `emergency_access_services` in `cell.tfvars` and release. Remove it afterwards |
| AWS itself, when the VPN or login fails | `break-glass` |

Limits: 1 hour per session, 15 minutes without activity. The start of each access raises a critical alarm; the e-mail contains the name of the person. So does every login with `break-glass`: Identity Center reports it in the account `management`, and the account `security` sends the alarm. Commands and output are kept for 400 days; avoid showing personal data. Steps: [runbooks.md](runbooks.md#emergency-access).

RDS, Kafka, Valkey and Fargate are operated by AWS: their operating systems cannot be entered by anybody on our side.

## Limits for everybody

Rules of the organization apply even to administrators of member accounts: no work with the root user, no switching off of recording and detection, no AWS users or keys, only the regions of the account, only small servers in development and testing. Two settings have one exception each: the general lock of S3 against public access is set by the pipeline or, in the first setup, by `break-glass`; the settings of GuardDuty are changed only by the pipeline of the account `security`. The identity service is exempt from the rule about regions, because it exists in only one. The rules do not apply to the management account; therefore it contains nothing else, and its root user is kept with a hardware key in a safe place.

## When somebody leaves

1. Block the person in the company directory or Identity Center. AWS, VPN and Grafana logins end; an open AWS session can last up to its limit of 8 hours, and is ended at once with "Delete active sessions".
2. Block the accounts in the CRM, WordPress and GitHub.
3. If the person was in `emergency` or `data-science`, change the passwords that they could read.
