# Decisions

| # | Decision | Reason | Price or limit |
|---|---|---|---|
| 1 | Three production cells: Ireland, Virginia, Sydney | Close to customers; a fault stays in one cell; personal data stays in its area | Almost three times the fixed costs |
| 2 | One AWS account per production cell, plus accounts for security, records, backups, shared parts | A mistake or stolen login reaches one part only | More setup once |
| 3 | Containers on ECS Fargate | No servers to maintain; simpler than Kubernetes for this number of services | Fargate runs the containers with its own runtime, see 12 |
| 4 | MariaDB on RDS, three separate servers per cell, and one for common reports in one cell | Same database as today; change-over and backups by AWS; evaluation is separate as required | AWS commits to 99.95 % |
| 5 | Kafka as Amazon MSK | Operated by AWS; login through roles | One of the larger fixed costs |
| 6 | ClickHouse on own servers | No AWS service; data stays in the region | We maintain two servers and three small coordinators |
| 7 | Card data only in fields of the payment gateway | Our servers never see card numbers; far smaller PCI DSS scope | The existing WordPress integration must support it |
| 8 | Two AI models in Amazon Bedrock: Claude Sonnet 4.6 and Claude Haiku 4.5 | No keys; data stays in the area of the cell. On the date of the check, newer models had no price for processing inside the EU and Australian areas in the AWS price list | Check again before going live: `scripts/check-models.sh` |
| 9 | RAG index in MariaDB (vector search) | No additional database | For many millions of texts a special database is faster |
| 10 | Valkey added | Page and object cache, sessions, job queues | Not in the original description |
| 11 | Private certificate authority added | Encrypted connections between services | $50 per month and cell |
| 12 | Podman first | Requirement | Used for building, testing and own servers. Fargate offers no choice of runtime, but runs the same OCI images |
| 13 | AWS Client VPN in each cell | Single sign-on, records, no server to maintain | Paid per connection and hour |
| 14 | Scheduler and scheduled jobs apart from the web servers | Tens of thousands of jobs must not slow down the CRM | Two more services |
| 15 | GitHub Actions with a plan that is applied by number and checksum | What is applied is exactly what was read | Two steps for each change |
| 16 | Direct commits to `main` | Decision of the owner | No review before the commit; the control is at *Apply* |
| 17 | 99.99 % is a goal | No AWS service in the path of an order promises it together | See [architecture.md](architecture.md#availability) |
| 18 | No second region ready to take over | Would nearly double costs or move personal data | A lost region means hours, up to 24 hours of data |
| 19 | Personal data masked by default for L2 support | People outside the area of the customer see it | Has to be implemented in the CRM |
| 20 | Limits: $5,000 per production cell, $1,000 for development and testing each | Decision of the owner | A busy month exceeds the production limit; alarms have steps up to 150 % and can follow past costs, see [costs.md](costs.md#flexible-alarms) |
| 21 | Australia starts without a read replica and with half the log storage | Smaller market; stays within the limit | RAG reads from the primary database |
| 22 | Development and testing: stopped at night, one data center for most parts, fewer private endpoints | Stay within the limit | Do not measure performance there |
| 23 | Alarms by e-mail, Telegram and on-call service; the service only for critical alarms of production and critical security findings | E-mail alone is noticed too late | Two outside companies see the names of alarms |
| 24 | No SMS from AWS | Senders must be registered in the UAE, India and the Philippines; the on-call service sends SMS itself | Without the on-call service there is no SMS |
| 25 | Budgets in units, currency and rate only in `config/money.tfvars` | Own currency can be used; one place to change | The rate has to be checked by hand, see [costs.md](costs.md#units-and-currency) |
| 26 | One folder `config/` for all values: whole system, kind of environment, single environment | Every value is entered once and is easy to find | A change of a common file concerns several environments; each still needs its own **Apply** |
| 27 | Versions are entered by the workflow **Release**, but **Plan** and **Apply** stay separate | No copying by hand between environments, none is skipped, a person still decides about production | Three starts per environment; the order is checked in the files, not on the servers |
| 28 | Chaos experiments with own scripts; permitted only in listed environments | Recovery, alarms and runbooks are checked before customers depend on them | An additional right in AWS for operations; production accounts must be removed from the list before the launch |
| 29 | One command switches between one and three locations; countries can follow one by one | Cheap start possible; customers of a country move before its visitors | Copying customers is a task of the applications: [locations.md](locations.md#from-one-location-to-three) |
| 30 | Common for all locations: totals in one reporting database, and a directory with the home location of each customer. CRMs ask each other over private connections; customer data is not copied | The central office sees one dashboard, travelling customers are found, customers can move one by one | About $350 per month for all environments; the CRM has to be extended: [common-data.md](common-data.md) |
| 31 | The reporting database is a separate server in the Irish cell, not in the account `shared` | Jobs, dashboard and VPN that use it are there; `shared` would need a network and a VPN of its own | If Ireland fails, reports fail too |

## Open points for the owner

- Domain name, AWS account numbers, GitHub repositories, receivers of alarms, on-call schedule, second factor policy.
- Names of payment gateways and banks, their addresses and rules for changing keys.
- Legal check of transfers of personal data to support in the Philippines and Brazil and to developers.
- Real duration of scheduled jobs, number of visits, number of helpdesk questions.
- Which CRM tables RAG needs.
- Legal check of questions between locations: personal data of EU customers is shown in the US or Australia, even if it is not stored there.
- Who belongs to the central office and sees common reports; currency, time zone and product numbers for comparisons.
