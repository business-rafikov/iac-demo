# Calculated costs

Written by `make costs` on 2026-12-29 from the public price list of AWS. Do not edit by hand.
Explanation, assumptions and ways to save: [costs.md](costs.md).

US dollars per month, on demand, without tax, discounts and support plan.

## Production, quiet start

| Part | production-eu start | production-us start | production-au start |
|---|---:|---:|---:|
| Containers (Fargate) | 685 | 685 | 821 |
| MariaDB (RDS) | 1,074 | 967 | 1,005 |
| Kafka (MSK) | 564 | 507 | 630 |
| Cache (Valkey) | 203 | 185 | 229 |
| ClickHouse (EC2) | 317 | 285 | 296 |
| Network inside AWS | 586 | 497 | 685 |
| VPN | 272 | 272 | 345 |
| Delivery to customers (CloudFront, WAF, media) | 88 | 88 | 103 |
| Certificates, keys, secrets | 66 | 66 | 66 |
| Monitoring and logs | 252 | 252 | 252 |
| Detection of attacks, record of changes | 100 | 100 | 100 |
| Backups | 255 | 255 | 180 |
| AI models | 110 | 110 | 110 |
| **Total** | **4,571** | **4,269** | **4,824** |
| Limit that raises alarms | 5,000 | 5,000 | 5,000 |

## Production, busy month

| Part | production-eu busy | production-us busy | production-au busy |
|---|---:|---:|---:|
| Containers (Fargate) | 890 | 890 | 1,068 |
| MariaDB (RDS) | 1,074 | 967 | 1,005 |
| Kafka (MSK) | 564 | 507 | 630 |
| Cache (Valkey) | 203 | 185 | 229 |
| ClickHouse (EC2) | 317 | 285 | 296 |
| Network inside AWS | 595 | 506 | 697 |
| VPN | 398 | 398 | 471 |
| Delivery to customers (CloudFront, WAF, media) | 541 | 541 | 686 |
| Certificates, keys, secrets | 66 | 66 | 66 |
| Monitoring and logs | 522 | 522 | 522 |
| Detection of attacks, record of changes | 200 | 200 | 200 |
| Backups | 255 | 255 | 180 |
| AI models | 1,100 | 1,100 | 1,100 |
| **Total** | **6,725** | **6,422** | **7,151** |
| Limit that raises alarms | 5,000 | 5,000 | 5,000 |

## Development and testing

| Part | development | testing |
|---|---:|---:|
| Containers (Fargate) | 33 | 45 |
| MariaDB (RDS) | 60 | 51 |
| Kafka (MSK) | 114 | 116 |
| Cache (Valkey) | 12 | 10 |
| ClickHouse (EC2) | 56 | 82 |
| Network inside AWS | 147 | 144 |
| VPN | 236 | 199 |
| Delivery to customers (CloudFront, WAF, media) | 30 | 30 |
| Certificates, keys, secrets | 66 | 66 |
| Monitoring and logs | 74 | 119 |
| Detection of attacks, record of changes | 50 | 50 |
| Backups | 0 | 0 |
| AI models | 55 | 55 |
| **Total** | **933** | **967** |
| Limit that raises alarms | 1,000 | 1,000 |

## Total

All five environments: **about $15,565 per month at the start**, about $22,199 in a busy month.

## Assumptions about use

| Per month | Production cell, start | Production cell, busy | Development, testing |
|---|---:|---:|---:|
| Visits | 100,000 | 1,000,000 | 0 |
| Requests per visit | 40 | 40 | 0 |
| Data delivered to customers, GB | 500 | 5,000 | 20 |
| Outgoing data to foreign services, GB | 100 | 300 | 50 |
| Stored media, GB | 500 | 1,000 | 50 |
| Technical logs, GB | 30 | 100 | 10 |
| Hours of VPN connections | 2,520 | 5,040 | 2,520 |
| AI requests, half for each model | 10,000 | 100,000 | 5,000 |
| Metric samples, million | 500 | 2,000 | 200 |
| Grafana users | 10 | 15 | 5 |
| Average number of containers compared with the minimum | 1.0 | 1.3 | 1.0 |

An AI request has on average 3,000 tokens of input and 400 of output.
