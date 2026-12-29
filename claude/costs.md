# Potential expenses

Calculated tables: [costs-calculated.md](costs-calculated.md). They are written by `make costs` from the sizes in `config/environments/` and the public price list of AWS, so they follow every change of size.

## Summary

| | Quiet start | Busy month | Limit |
|---|---:|---:|---:|
| Production `eu`, with the reporting database | $4,800 | $6,900 | $5,000 |
| Production `us` | $4,300 | $6,500 | $5,000 |
| Production `au` | $4,900 | $7,200 | $5,000 |
| Development | $950 | $950 | $1,000 |
| Testing | $1,000 | $1,000 | $1,000 |
| **All cells** | **$15,900** | **$22,600** | **$17,000** |
| Accounts `shared`, `security`, `log-archive`, `backup`, `management` | $50–200 | $100–300 | own limits |

Rounded, per month, without tax and without discounts. **Testing and development almost reach their limit of $1,000:** the first alarms at 50 and 80 % are normal there; at 100 % nothing new can be created.

[Common reports and the connection between locations](common-data.md) are contained with about $350 for all environments. The customer directory costs a few dollars: AWS counts single requests, and data between locations is paid by volume.

**A busy month exceeds the approved limit of $5,000 per production cell.** The limit only raises alarms; production is never stopped. The cause is AI and delivery, both of which grow with sales. Its alarms are therefore flexible, see [Flexible alarms](#flexible-alarms).

"Quiet start" means 100,000 visits and 10,000 AI requests per cell and month, "busy" ten times as much. All assumptions are at the end of the calculated page. They are guesses until real numbers exist: change them in `scripts/costs.py`.

## Accuracy

| Part | Source |
|---|---|
| Containers, MariaDB, Kafka, Valkey, ClickHouse servers, network, VPN, certificates, secrets, Grafana | Downloaded price list; sizes from the code |
| AI models | Price list, entered by hand for the EU, US and AU areas. Development uses worldwide processing, which costs slightly less |
| CloudFront, firewall, S3, logs, metrics, detection of attacks, backups | **Estimates with rounded prices.** Compare with the first real bill |

Telegram is free; the functions and secrets for alarms cost a few dollars for all accounts together. **The on-call service is paid to its provider for each person** and is not contained: see the current [prices of PagerDuty](https://www.pagerduty.com/pricing/).

Not contained: AWS support plan (Business costs a share of the bill), tax, domain, GitHub plan and minutes, payment gateways, data transfer between data centers, app stores, people.

## What costs most

1. **MariaDB**, $1,000–1,250 per production cell: two data centers double the price.
2. **AI models**, $110 to $1,100: 3,000 tokens of input and 400 of output cost 1.7 cents with model A and 0.6 cents with model B.
3. **Containers**, $700–1,100.
4. **Kafka**, $500–630, almost independent of use.
5. **Network**, $500–700: NAT gateways in three data centers and private endpoints.

Fixed costs without a single visitor are about $4,000 per production cell. This is the price of three separate cells in several data centers.

## Ways to save

| Measure | Saves about | Consequence |
|---|---:|---|
| Commit for 1 year to MariaDB, Valkey and Fargate, after 2–3 months of measuring | 20–35 % of these parts | Payment even without use |
| Start with one or two production cells | $4,300–4,800 per cell | Longer response times for distant customers; personal data in a foreign area. One command: [locations.md](locations.md) |
| Send simple AI questions to model B | up to 65 % of model A | Quality has to be proved by the evaluation service |
| Reuse the fixed part of AI prompts (prompt caching) | depends on the length of the prompt | Change in the application |
| Smaller Kafka brokers `kafka.t3.small` in a small cell | $400 | Less throughput; not recommended by AWS for heavy load |
| Fewer private endpoints in production | $150–250 | Calls to AWS run through NAT |
| Stop testing when nothing is tested | up to $500 | Has to be started again |

## Protection against unexpected bills

```mermaid
flowchart LR
  a[1 Hard limits] --> b[2 Alarms on use] --> c[3 Unusual costs] --> d[4 Monthly limit]
```

| Level | What | Reacts within |
|---|---|---|
| 1 | Upper limits of scaling; only small servers in development and testing; only permitted regions; limits per address; model limits | at once |
| 2 | Alarms for tokens, requests, outgoing traffic, logs, share of quotas | minutes |
| 3 | AWS recognizes unusual costs | about a day |
| 4 | Alarms on the monthly limit, the forecast and a single day; own limits for AI and CloudFront | hours |

At 100 % in **development and testing**, new servers, databases, tasks and AI calls are forbidden automatically. **Production** only raises alarms: a stopped sales system costs more than a bill.

### Units and currency

All budgets in the configuration are written in **units**. What a unit is worth is entered once, in `config/money.tfvars`; no other file with settings names a currency.

`amount for AWS = units × unit.amount × aws.rate`

| Wish | `unit` | `aws` | 5,000 units are |
|---|---|---|---|
| Dollars (now) | `amount = 1, currency = "USD"` | `rate = 1` | $5,000 |
| Euros | `amount = 1, currency = "EUR"` | `rate = 1.10` | €5,000, for AWS $5,500 |
| Hundreds of dirhams | `amount = 100, currency = "AED"` | `rate = 0.2723` | 500,000 AED, for AWS $136,150 |

The rates are examples: enter the current one, meaning how many dollars 1 of your own currency buys.

- **AWS itself counts in US dollars**, also when the bill is paid in another currency. Therefore the rate is necessary, and alarms and the AWS console show dollars.
- **The rate is fixed on purpose.** With a daily rate the limits would change without anybody deciding it. Check it every quarter or after a large change.
- **A new rate or unit changes the limits of all accounts** after **Plan** and **Apply** of the stack `account` in each of them. If only the unit changes, adapt the budgets too.
- `make costs` writes the [calculated tables](costs-calculated.md) in your currency. Texts written by hand, such as this page and `README.md`, stay in dollars.

### Flexible alarms

Everything is in one file, `config/budgets.tfvars`, with budgets in [units](#units-and-currency). `production` applies to the three production accounts, `other` to all others:

| Value | Production | Other accounts | Meaning |
|---|---|---|---|
| `monthly` | 5,000 units | 100–1,000 units | Fixed reference |
| `alerts.month_percent` | 50, 80, 100, 125, 150 | 50, 80, 100 | Steps of real costs; 150 % is 7,500 units |
| `alerts.forecast_percent` | 100, 150 | 100 | Steps of the forecast for the month |
| `alerts.day_percent` | 150 | 150 | One day compared with the average day |
| `alerts.unusual_minimum` | 20 units | 20 units | Smaller unusual costs raise no alarm; at least 1 % of the monthly limit |
| `alerts.adaptive` | off | off | Also compare with real past costs |

**Adaptive alarms** follow the business: AWS sets the amount to the average of the last 3 months and raises an alarm at 130 % of it. The daily alarm then compares with the last 14 days. Numbers can be changed, for example `adaptive = { months = 6, month_percent = 120 }`. Switch them on with `adaptive = {}` under `alerts.production` or `alerts.other` **after the first full month of costs**; before that there is no average.

The fixed limit stays active in addition: an average gets used to slowly growing waste, a fixed limit does not. In the accounts under `stop_at_limit` the automatic stop always uses the fixed limit.

AWS reports costs with a delay of up to a day. Only levels 1 and 2 stop a fast mistake.
