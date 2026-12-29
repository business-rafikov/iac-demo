# Architecture

## Idea

The global ecommerce system runs in three independent **cells**, each in its own AWS account and region. A visitor uses the nearest cell. A fault, a bad release or a used-up limit in one cell does not reach the others. Personal data stays in the cell where the customer lives. What the cells have in common is small and contains no names or addresses: [common-data.md](common-data.md).

| Cell | Serves | Region | Second copy of backups | Account |
|---|---|---|---|---|
| `eu` | EU and neighbor affiliated countries; all countries that are not in a list | Ireland, `eu-west-1` | Frankfurt, `eu-central-1` | `production-eu` |
| `us` | US, Canada | Virginia, `us-east-1` | Oregon, `us-west-2` | `production-us` |
| `au` | Australia, New Zealand | Sydney, `ap-southeast-2` | Melbourne, `ap-southeast-4` | `production-au` |
| `development` | Development team | Mumbai, `ap-south-1` | none | `development` |
| `testing` | Acceptance before production | Ireland, `eu-west-1` | none | `testing` |

Countries are assigned in `config/cells.tfvars`. Moving a country changes where its visitors are sent; it does not move their data. All countries can also be served from one location: [locations.md](locations.md). The list says where a visitor is served, not where goods are sold: sales, payment and delivery by country, including sanctions, are rules of the application.

## One cell

Pictures for a first overview are in the [README](../README.md#how-the-components-work-together); they are drawn by `scripts/diagrams.py` (`make diagrams`). The following charts show more details.

```mermaid
flowchart TB
  customers[Customers: browser and mobile app]
  partners[Payment gateways and banks]
  staff[Team and L2 support]

  subgraph edge[CloudFront locations worldwide]
    waf[Firewall and limits] --> cdn[Cache]
  end

  subgraph vpc[Private network of the cell]
    lbedge[Load balancer edge]
    lbaccess[Load balancer access]
    subgraph app[Containers on Fargate]
      wp[WordPress web]
      wpw[WordPress webhooks]
      wpa[WordPress admin]
      api[Mobile API]
      crmhook[CRM webhooks]
      crmweb[CRM web]
      crmapi[CRM API]
      sched[CRM scheduler]
      jobs[CRM jobs and worker]
      loc[CRM for other locations]
      rag[RAG and agent]
      eval[Evaluation]
      log[Logging service]
    end
    subgraph data[Data]
      crmdb[(MariaDB CRM)]
      wpdb[(MariaDB WordPress)]
      evaldb[(MariaDB evaluation)]
      repdb[(MariaDB reports, only in one cell)]
      cache[(Valkey: cache and queues)]
      kafka[[Kafka]]
      ch[(ClickHouse)]
    end
  end
  bedrock[Two AI models in Amazon Bedrock]
  media[(Media in S3)]
  grafana[Grafana]
  dir[(Customer directory)]
  exchange[(Totals of all locations)]
  others[CRM of other locations]

  customers --> waf
  partners -- webhooks --> waf
  cdn --> lbedge
  cdn --> media
  lbedge --> wp & wpw & api & crmhook
  staff -- VPN --> lbaccess
  staff -- VPN --> grafana
  lbaccess --> wpa & crmweb
  wp & wpw & wpa & api --> crmapi
  crmapi --> rag
  rag --> bedrock
  eval --> bedrock
  wp & wpw & wpa --> wpdb
  crmapi & crmweb & crmhook & jobs --> crmdb
  crmweb --> evaldb & repdb
  crmapi & crmweb & jobs --> dir
  crmapi & crmweb & jobs -- private connection --> others
  others -- private connection --> loc -- read only --> crmdb
  jobs <--> exchange
  jobs --> repdb
  eval --> evaldb
  rag -- read only --> crmdb
  sched --> cache --> jobs
  kafka --> log --> ch
  ch --> grafana
```

Every service sends events to Kafka and may send records to the logging service; these lines are left out of the picture.

## Services

| Service | Reached from | Purpose |
|---|---|---|
| `wordpress-web` | Internet | Website. Refuses `/wp-admin` |
| `wordpress-admin` | VPN | The same image with the administration switched on |
| `wordpress-webhooks` | Payment gateways | Own containers, so that load on the website cannot delay confirmations of payments |
| `mobile-api` | Internet | REST API of the app; calls the CRM API |
| `crm-web` | VPN | CRM for the team and L2 support, with the modules for evaluation results and, in one cell, for reports of all locations |
| `crm-api` | Inside only | REST API for WordPress, mobile API and RAG |
| `crm-webhooks` | Banks | Confirmations of banks |
| `crm-scheduler` | Nobody | Exactly one container. Puts due jobs into the queue and does nothing else |
| `crm-jobs` | Nobody | Works on scheduled jobs; grows with the queue |
| `crm-worker` | Nobody | Jobs caused by requests: e-mails, synchronization |
| `crm-locations` | CRM of other locations, private | Answers questions about customers who are at home here; reads only |
| `rag-agent` | Inside only | L1 helpdesk and customer workflows |
| `evaluation` | Nobody | Compares the two AI models |
| `logging` | Inside only | Writes records and Kafka events to ClickHouse |
| `otel-collector` | Inside only | Receives metrics and traces |

The list, the permitted calls and the secrets of each service are one table: `stacks/cell/services.tf`. Sizes are in `config/environments/`.

## CRM scheduler

The scheduler is separated twice from the servers that answer requests:

1. `crm-scheduler` decides *what is due* and writes it into the queue `scheduled`. One container is enough for any number of jobs. A new version starts only after the old one has stopped, so a job is not queued twice.
2. `crm-jobs` *does the work*. Production starts with 2 containers and grows to 12, one for about every 100 waiting jobs.

50,000 jobs per day are 0.6 per second on average. With 10 seconds per job this needs 6 parallel jobs; the starting size has to be confirmed with the real duration of jobs. Part of these containers is cheaper Spot capacity, which AWS may take back with two minutes' notice. Requirements for the application: jobs can be repeated without harm, a job is returned to the queue when the container stops, and long jobs are divided into parts below one minute (the time a container gets to finish) or run in `crm-worker`.

## Paths of data

**Purchase in the browser**

```mermaid
sequenceDiagram
  participant B as Browser
  participant W as WordPress
  participant G as Payment gateway
  participant H as WordPress webhooks
  participant C as CRM API
  participant K as Kafka
  B->>W: Order
  W->>C: Create order
  W-->>B: Payment form of the gateway
  B->>G: Card data
  G->>H: Webhook: paid
  H->>H: Check signature, refuse repetition
  H->>C: Order is paid
  C->>K: Event
```

Card data goes from the browser to the fields of the gateway and never reaches our servers. This is a decision on scope, see [decisions.md](decisions.md).

**Question to the AI helpdesk**

```mermaid
sequenceDiagram
  participant A as App or website
  participant C as CRM API
  participant R as RAG and agent
  participant D as CRM replica and index
  participant M as AI model A or B
  participant E as Evaluation
  A->>C: Question
  C->>R: Question and rights of the customer
  R->>D: Relevant data
  R->>M: Question with data
  M-->>R: Answer
  R-->>C: Answer
  C-->>A: Answer
  R->>E: Conversation, through Kafka
  E->>E: Score of the model
```

If `replica_count` is 0 (Australia, development, testing), RAG reads from the primary server.

**Catalog.** Suppliers and catalog are maintained in the CRM of the cell `eu`. Its jobs write an export into a bucket of the shared account; the jobs of the other cells read it. The export contains products only, never personal data.

**Customers of other locations, common reports:** [common-data.md](common-data.md).

## Accounts

| Account | Contents |
|---|---|
| `management` | Organization, accounts, people and their rights. No servers |
| `security` | GuardDuty, Security Hub, Access Analyzer for all accounts |
| `log-archive` | Record of all actions, locked for a year |
| `backup` | Copies of production backups that nobody can delete |
| `shared` | Public DNS, routing by country, images, customer directory, exchange of catalog and reports, alarms on these parts |
| `development`, `testing`, `production-*` | One cell each |

## Availability

The goal is 99.99 %: at most 4.4 minutes of failure per month. What the configuration does for it:

- production services run in three data centers, databases and cache in two with automatic change-over, Kafka and the ClickHouse coordination in three;
- releases go to 10 % of visitors first and return by themselves on errors;
- cells are independent. Only questions about customers of another cell need that cell.

**This is a goal and not a guarantee.** AWS itself commits to 99.95 % for MariaDB with two data centers, and a change-over takes one to two minutes. The website shows cached pages during that time only as far as the application permits caching. There is no automatic change of a whole cell to another region: it would copy personal data between legal areas or need a second set of servers at almost double the price.

| Event | Data lost at most | Time until work continues |
|---|---|---|
| A container or data center fails | none | up to 2 minutes |
| Wrong deletion in a database | about 5 minutes | 1–2 hours, restore to a moment |
| Whole region is lost | up to 24 hours, last daily copy | several hours, new cell from code and backups |

The last two rows are design values. They become facts after a rehearsal: [runbooks.md](runbooks.md#backup).

## Layout of the code

| Folder | Contents |
|---|---|
| `modules/` | Reusable parts, for example one MariaDB server |
| `stacks/` | What is deployed together; each has its own state |
| `config/` | The whole configuration: only values, no code |
| `scripts/`, `.github/workflows/` | Checks and delivery |
| `chaos/` | Chaos experiments, which inject faults on purpose: [chaos-engineering.md](chaos-engineering.md) |
| `containers/` | Images that belong to the infrastructure |

### Configuration

All values are in one folder, `config/`, on three levels. A value is entered only once, on the highest level where it is the same:

| Level | Place | Example |
|---|---|---|
| Whole system | `config/*.tfvars`, one file per subject | Domain, currencies, addresses of people |
| Kind of environment | `config/environments/production.tfvars`, `nonproduction.tfvars` | Sizes of servers, rights in the VPN |
| One environment | `config/environments/<account>/` | Night hours for maintenance, released versions |

A file of one environment wins over its kind: an entry such as `cache` or `databases` in `cell.tfvars` replaces the whole entry, not single values in it.

**Whole system:**

| File in `config/` | Contents | Explained in |
|---|---|---|
| `common.tfvars` | Project, own domain, this GitHub repository, AWS organization, accounts and their regions, groups of people | [README.md](../README.md#1-prepare), [ci-cd.md](ci-cd.md#which-repositories-may-log-in) |
| `contacts.tfvars` | E-mail addresses, Telegram groups, on-call service, who receives which alarm | [monitoring.md](monitoring.md#receivers) |
| `money.tfvars` | Value of a budget unit, currency, exchange rate | [costs.md](costs.md#units-and-currency) |
| `budgets.tfvars` | Limits and cost alarms of all accounts | [costs.md](costs.md#flexible-alarms) |
| `cells.tfvars` | Cells with their countries, owners of catalog and reports, private addresses between locations | [locations.md](locations.md), [common-data.md](common-data.md#switching-it-on) |
| `locations.tfvars` | Open locations, and countries that still wait for their move; written by `scripts/locations.py` | [locations.md](locations.md) |
| `chaos.tfvars` | Blast radius: environments in which chaos experiments are permitted | [chaos-engineering.md](chaos-engineering.md#blast-radius) |
| `networks.tfvars` | Private addresses of all environments | [network-and-vpn.md](network-and-vpn.md#ip-addresses) |
| `feature-flags.tfvars` | New features by environment and country | [ci-cd.md](ci-cd.md#features-by-region-and-country) |
| `domains.tfvars` | Foreign names that servers may call | [network-and-vpn.md](network-and-vpn.md#dns) |
| `repositories.tfvars` | GitHub repositories of the applications and the images they may store | [ci-cd.md](ci-cd.md#which-repositories-may-log-in) |
| `vpn-login/<account>.xml` | Company login for the VPN of an environment, exported from AWS | [network-and-vpn.md](network-and-vpn.md#setting-it-up) |
| `ai-models.tfvars` | The two AI models, where they process data, token limits | below |

**One environment**, in `config/environments/<account>/`:

| File | Contents |
|---|---|
| `account.tfvars` | Name, kind and main region |
| `cell.tfvars` | Short name, region for copies, hours of maintenance and rest, deviations from the kind |
| `releases.tfvars.json` | Released versions of all images as digests (`sha256:…`), see [ci-cd.md](ci-cd.md#release-of-an-application) |
| `<stack>.tfvars` | Values of a stack that exists only in this account |

Released versions are here and not in a common file, because a version goes through development and testing before production: they are versions of the applications, differ between environments and change with every release (`config/environments/<account>/releases.tfvars.json`).

`scripts/tf.sh` gives each stack only the files it needs. Secrets never belong here; they are in Secrets Manager.

### Identical files

Terraform treats every stack and module as a program of its own and reads only the files in its folder. A few files therefore exist several times. They contain declarations and versions, never values: values are entered once in `config/`.

| File | Copies | Why | When you change it |
|---|---|---|---|
| `stacks/*/common.tf` | All 8 stacks | Declares the settings that every stack receives from `config/` | Change all copies. `scripts/check_common.py` fails if one differs |
| `stacks/*/tests/mocks/aws.tfmock.hcl` | All 8 stacks | Simulated answers of AWS for the tests | The same, with the same check |
| `stacks/*/versions.tf` | 6 stacks; `cell` and `grafana` differ | Versions of Terraform and the AWS provider, login to the account | Keep the versions the same everywhere; `cell` and `grafana` have additional providers. `scripts/check_common.py` compares the version of the AWS provider |
| `stacks/*/.terraform.lock.hcl` | The same 6 stacks | Exact versions and checksums of the providers | Never by hand: Terraform writes it |
| `modules/*/versions.tf` | 11 modules; `cache`, `clickhouse` and `mariadb` share a second form | Smallest versions with which the module works; the second form adds the provider for random passwords | Only if a module needs a newer version |
| `stacks/{backup,log-archive,security}/tests/*.tftest.hcl` | 3 stacks | Simplest test: the plan can be calculated | Each may get tests of its own |

`config/environments/<account>/releases.tfvars.json` is the same everywhere only until the first release. These files are meant to differ: a version reaches development first and production last.

`scripts/check_common.py` also compares the Terraform version of the workflows with `.terraform-version`, and the list of tests in `Makefile` with `check.yml`.

To change a file of the first two rows, edit the copy in `stacks/cell` and copy it to the others:

```bash
for stack in stacks/*/; do
  [ "$stack" = stacks/cell/ ] && continue
  cp stacks/cell/common.tf "$stack"
  cp stacks/cell/tests/mocks/aws.tfmock.hcl "${stack}tests/mocks/"
done
```

### Changing an AI model

1. Enter the new name under `only` for one environment, for example `only = { development = { a = "<name of the model>" } }`. The other environments keep the old model.
2. Check that the model is offered there: `scripts/check-models.sh development`.
3. If the new model has other prices, enter them in `AI_PRICES` in `scripts/costs.py` and run `make costs`; without a price the script stops.
4. **Plan** and **Apply** the stack `cell`, then compare the answers with the evaluation service.
5. Repeat with `testing`. When the result is good, move the name to `models`, empty `only`, and apply one environment after the other.

Names are entered without the area, for example `anthropic.claude-sonnet-4-6`. The area comes from `areas`: `eu`, `us`, `au`, `apac` or `global`. Production refuses `global`, because questions of customers would leave their legal area.
