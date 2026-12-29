# Runbooks

First steps for alarms. The titles are linked from the alarms, do not rename them.

For every critical alarm: say in the team channel that you are working on it; look at which cell is concerned; look at the latest release and flag change, because most faults follow a change; write down times.

## Service

*Errors, slow responses, failed release.*

1. Dashboard "Services": one service or all? If all, continue with [Database](#database) and [Kafka](#kafka).
2. Was something released in the last hour? Return it: **Release** with the earlier version from the history of `releases.tfvars.json`, Plan, Apply. A running release stops at once with *ECS → service → Deployments → Roll back*.
3. Was a flag changed? Remove the environment in `config/feature-flags.tfvars`, Plan, Apply.
4. No change: look at the logs of the service (`/<project>-<cell>/…`) and at traces in X-Ray.

## Business

*Orders fell, operations fail, payments differ.*

1. Buy something yourself, in the browser and in the app.
2. Orders fell without errors: ask marketing for campaigns, look at a holiday, look at cached pages and at the payment page.
3. **Payments differ:** do not correct anything by hand. Stop the job that compares or books payments, export the affected payments from the gateway and the CRM, inform finance.
4. Look at the status page of the payment gateway.

## Webhooks

1. Which provider? Look at `webhook_received_total` by result.
2. Refused signature: was the key changed at the provider? Compare it with the secret `…/external/payment-gateways` or `…/external/banking-api`.
3. Blocked before the service: look at blocked requests in WAF, rules `webhook-paths` and `webhook-sources`. The provider may have new addresses.
4. After the repair, ask the provider to repeat the messages. The application must ignore those it already knows.

## Scheduler

1. *Silent or not measured:* does `crm-scheduler` run? Look at its log. `aws ecs update-service --force-new-deployment` starts it again. Never set it to two.
2. *Jobs wait:* is `crm-jobs` at its maximum? Then see [Scaling](#scaling). If not, look for one slow kind of job and at the database.
3. *Jobs fail:* look at the errors by kind of job. A foreign API that does not answer is the usual cause.
4. After an outage check which jobs were missed. The scheduler does not add them by itself unless the application does.

## AI

1. *A model fails:* look at quotas of Bedrock and the AWS status. Send all requests to the other model with a flag. If both fail, hand customers over to L2.
2. *Tokens:* which workflow or customer? Limit it in the application. Typical causes are an endless loop of the agent and very long inputs.
3. *One customer:* limit or block the account; look for automated questions.

## Monitoring

*No metrics.* Alarms based on metrics are blind now.

1. Does `otel-collector` run? Look at its log for refused writes.
2. Watch CloudWatch and the website by hand until metrics return.

*Alarms do not reach Telegram or the on-call service.* E-mails still arrive; watch them until the channel works.

1. Read the log group `/aws/lambda/<project>-<cell>-alarms-<channel>`. `HTTP 401` or `403`: wrong token. `HTTP 400`: wrong group or key. `ResourceNotFoundException`: the secret is still empty. `HTTP 429` or `5xx`: the service is overloaded or down.
2. Correct the secret or `config/contacts.tfvars`, then test: [monitoring.md](monitoring.md#testing-the-channels).

## Edge

*Not reachable from outside, server errors, few cached pages.*

1. Open the site from a phone without VPN. Look at the AWS status for CloudFront and Route 53.
2. Errors from the servers: [Service](#service).
3. Many blocked customers: look at the WAF rule that blocks them. Set only this rule to count, never switch off the whole firewall.
4. Few cached pages: did a release change `Cache-Control` or add a cookie? See [performance.md](performance.md).

*Alarm `…-shared-router-…`: the common address fails, all locations are affected.* The addresses of the locations (`eu.<domain>` and others) still work; tell customers and the app to use them. Did **Apply** of the stack `shared` change the function? Return the change.

*Alarm `…-shared-dnssec-…`: public names cannot be signed.* Is the key "DNSSEC" in KMS of the account `shared` (region `us-east-1`) disabled or waiting for deletion? Enable it or cancel the deletion. If the key is lost, first remove the DS record at the registrar and wait until its time to live has passed; only then switch signing off. In the other order the whole domain becomes unreachable.

## Overuse

*Unusual requests, traffic, logs, quotas or costs.*

1. Find out what grows: requests (WAF), outgoing traffic (flow log), logs (log groups by size), costs (Cost Explorer by service).
2. Attack: lower `edge.rate_limit` or block the country or address in WAF.
3. Loop in a service: return the release or lower its `max`.
4. **Unknown outgoing traffic can be data theft.** Do not delete the container. Follow "Suspicion of an attack" below.
5. A quota at 80 %: ask AWS for more now; it can take days.

## Database

1. CPU or slow reading: find the query in Performance Insights. Stop it or the job that starts it.
2. Connections: which service opened them? A new number of containers times connections, or connections that are not closed.
3. Storage: it grows by itself until `max_storage_gb`; then raise this value.
4. Replica behind: a long change on the primary. RAG gives older answers, nothing else is affected.
5. The primary failed: the change-over is automatic and takes 1–2 minutes. Check afterwards that services have connected again.

## Cache

1. Memory above 85 %: which keys grow? Queues are stored here too; many waiting jobs fill it, see [Scheduler](#scheduler).
2. A larger node: `cache.node_type` in `cell.tfvars`. Queues keep their contents; expect a short interruption.
3. **Do not empty the cache:** sessions and waiting jobs would be lost.

## Kafka

1. Parts offline: look at the state of the brokers in MSK. AWS replaces a broken broker by itself.
2. Disk above 85 %: raise `max_storage_gb`, or shorten the time that events are kept.
3. Sales continue without Kafka only if applications keep events and send them later. Check this.

## ClickHouse

1. Server down: *EC2 → server → status*. The second server continues to answer. Start it again, or let Terraform create a new one.
2. Setup failed: look at `/var/log/cloud-init-output.log` in a recorded session, see [Emergency access](#emergency-access).
3. Disk above 80 %: raise `data_storage_gb`, or lower `data_retention_days`.
4. After a long outage, events are written from Kafka again, up to its 7 days.

## Scaling

1. *Service at its maximum:* real customers or an attack? For customers raise `max` in `cell.tfvars`. First check that connections of the database are sufficient: [autoscaling.md](autoscaling.md#data).
2. *Larger database:* change `instance_class`. In production the change-over takes 1–2 minutes; do it in the quiet hours.
3. *More brokers or larger ones:* `kafka.instance_type`; brokers are replaced one after another.

## Other locations

*Questions about customers of another location fail or are unusually many, totals are late.* Shops work; only customers who are at home elsewhere are affected.

1. *Many questions:* which service asks, and for whom? Read `platform.audit`. A loop: return the release. **Possible data theft:** remove the address of the location in `config/cells.tfvars`, Plan, Apply; this cuts the connection. Then follow "Suspicion of an attack" below.
2. *They fail for one location:* does `crm-locations` run there? If the whole location is down, solve that first; customers see "temporarily unavailable".
3. *They fail for all:* is the secret `external/locations` the same everywhere? Did somebody change `customer_api_addresses`?
4. *No containers for answers:* look at the log of `crm-locations`; it uses the same version as the rest of the CRM.
5. *The customer directory refuses requests:* a loop or an attack? Treat it like "Many questions". For more real customers raise `directory_limits` in `config/environments/shared/shared.tfvars`.
6. *Totals are late:* look at the last file of the location in the bucket `<project>-reports-exchange-…`. If it is missing, look at its `crm-jobs`; if it is there, at `crm-jobs` in the location of the reporting database.

## Backup

1. A failure: read the message in AWS Backup, then start the backup by hand.
2. **Restore one database to a moment:** *RDS → Restore to point in time* creates a new server. Check the data there, then copy the missing rows, or make it the main server. Never overwrite the old one.
3. **Region is lost:** decide with the owner. Create a cell in the second region from this repository with new values, restore the databases from the copy there, then change the country table in `shared`.
4. **Rehearse** both every six months, the first with `backup-restore` ([chaos-engineering.md](chaos-engineering.md)), and enter the real times in [architecture.md](architecture.md#availability).

## VPN

1. Many refused logins: one user or many? One: ask. Many unknown names: an attack on the login, inform the owner.
2. Nobody can connect: is the certificate of the endpoint valid, did the metadata in `config/vpn-login/` change, does the login work in the AWS portal?
3. The VPN stays down during an incident: use `break-glass`.

## Drift

*The nightly comparison found differences between AWS and the code, or could not compare them.*

1. Open the run from the e-mail, then the red job. The step *Compare* lists each difference: `~` changed, `-` exists only in AWS, `+` only in the code.
2. Was a commit not applied yet, or do services in development and testing rest at the weekend? Then nothing is wrong.
3. Who changed it? Search for the resource in CloudTrail. **Nobody of the team: treat it as an attack,** see [Emergency access](#emergency-access).
4. Is the change right? Bring it into the code. Is it wrong? **Plan**, read it, **Apply**: this restores the state of the code.
5. The comparison itself failed: read the last step in the log. Often a new account or stack in `DRIFT_TARGETS` was not applied yet.

## Emergency access

Only if dashboards and logs are not enough.

1. Open an incident and write down the reason. Connect to the VPN. Log in with the right `emergency` of the account.
2. **ClickHouse server:** `aws ssm start-session --region <region> --target <server>`
3. **Data stores:** `scripts/run-task.sh <account> toolbox`, then the printed command. Read a password directly before using it: `aws secretsmanager get-secret-value --secret-id <project>-<cell>/db/<user>`. Type it at the hidden prompt and never into the command line, because the session is recorded.
4. **Container of a service:** add its name to `emergency_access_services`, Plan, Apply, then `aws ecs execute-command`.
5. **Events in Kafka:** `kafka-read <topic>` in the toolbox. It only reads. Usually ClickHouse is simpler, because it has the same contents.
6. Prefer reading. A second person watches every change of data. Take a snapshot of the database first.
7. Afterwards: end the session, stop the toolbox, remove the name from `emergency_access_services`, bring manual changes into the code (**Drift** shows them), change the passwords that were read.

**`break-glass`** gives all rights without the VPN and is only for the case that the normal way fails. Every login raises a security alarm. Nobody announced it: ask the other owner at once, and if it was neither of you, treat it as an attack. Each use is examined afterwards by the other owner.

**Suspicion of an attack:** keep evidence, do not delete servers or logs. Remove the network connection of the affected service through its security group, end sessions of affected people, change affected secrets, inform the owner. Reports about personal data have legal deadlines, in the EU and the UK 72 hours.
