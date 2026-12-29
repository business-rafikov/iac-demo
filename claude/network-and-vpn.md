# Network, DNS, IP addresses, firewalls and VPN

## What is reachable from the internet

This list is complete. Everything else is private. A new entry needs a line here first.

| Address | For | Protected by |
|---|---|---|
| `<domain>`, `www.<domain>`, `api.<domain>` | Leads visitors and the app to their cell | Firewall; calls no server |
| `<cell>.<domain>` | Website | Firewall, limits per address |
| `<cell>.<domain>/media/*` | Images and videos | Only CloudFront can read the bucket |
| `api.<cell>.<domain>` | Mobile app | Firewall, limits, login in the application |
| `hooks.<cell>.<domain>/webhooks/payments/*` | Payment gateways | Only these paths; signature checked by the application; optionally only named addresses |
| `hooks.<cell>.<domain>/webhooks/banking/*` | Banks | The same |
| Client VPN, UDP 443 | Team and support | Single sign-on with a second factor |

`<cell>` is `eu`, `us` or `au`. **Development and testing** have the same names, but their firewall refuses everything except webhooks for test payments and addresses in `edge.preview_cidrs`. The team opens them through the VPN.

**Not covered by the VPN:** the AWS console, the AWS API and GitHub are services of other companies on the internet. They are protected by single sign-on and a second factor. Rights that reach customer data or servers work additionally only from our network: [access-control.md](access-control.md).

## Path of a request

```mermaid
flowchart LR
  internet((Internet)) --> r53[Route 53 with DNSSEC] --> cf[CloudFront: TLS, firewall, cache]
  cf -- private connection --> edge[Tier edge: load balancer]
  user((Team)) --> vpn[Client VPN] --> access[Tier access: load balancer, Grafana]
  edge & access --> app[Tier app: containers]
  app --> data[Tier data: MariaDB, Valkey]
  app --> analytics[Tier analytics: Kafka, ClickHouse]
  app -- one service only --> other((CRM of other locations))
  app --> nat[NAT gateways with fixed addresses] --> foreign((Gateways, banks, push))
```

No server or load balancer has a public address. CloudFront connects to the private load balancer through a VPC origin, so the firewall cannot be bypassed.

## IP addresses

| Network | Servers | VPN clients |
|---|---|---|
| `eu` | `10.10.0.0/16` | `10.110.0.0/20` |
| `us` | `10.20.0.0/16` | `10.120.0.0/20` |
| `au` | `10.30.0.0/16` | `10.130.0.0/20` |
| `development` | `10.40.0.0/16` | `10.140.0.0/20` |
| `testing` | `10.50.0.0/16` | `10.150.0.0/20` |

They are entered in `config/networks.tfvars`; overlapping ranges are refused. The networks are not connected to each other. Locations reach one single service of each other through [private connections](#between-locations). Each tier is a /19 with a /21 for each of three data centers:

| Tier | Example in `eu` | Contents | To the internet |
|---|---|---|---|
| public | `10.10.0.0/19` | NAT gateways only | yes |
| edge | `10.10.32.0/19` | Load balancer behind CloudFront | no |
| app | `10.10.64.0/19` | Containers | only through NAT |
| data | `10.10.96.0/19` | MariaDB, Valkey | no |
| analytics | `10.10.128.0/19` | Kafka, ClickHouse | only through NAT |
| access | `10.10.160.0/19` | Internal load balancer, VPN, Grafana | no |
| endpoints | `10.10.192.0/19` | Private connections to AWS services | no |

**Outgoing addresses** are fixed: three per production cell, one in development and testing. `terraform output outgoing_addresses` shows them for the allow lists of banks and gateways.

**IPv6:** customers can use it up to CloudFront. The private network uses IPv4 only.

## DNS

| Zone | Where | Contents |
|---|---|---|
| `<domain>` | Account `shared`, public, DNSSEC | Names of all cells. Each cell can change only its own names |
| `internal.<cell>.<domain>` | Each cell, private | `crm`, `wordpress`, ClickHouse. Visible only inside the network and on the VPN |
| `customers.<cell>.<domain>` | Private, in the other open locations | Private address of the CRM of this cell |
| `<cell>.<domain>` in development and testing | Private | Leads VPN users directly to the site |

Only Amazon may issue certificates for the domain (CAA). Until a mail service is chosen, records state that the domain sends no e-mail; set `sends_mail = true` in `config/environments/shared/shared.tfvars` and add the records of the service at that time.

**Outgoing names.** Security groups cannot filter by name, so the resolver does it: containers can resolve only AWS and the names in `config/domains.tfvars`. Production blocks other names, development and testing only record them. Before the first production release, collect the recorded names, and **add your payment gateways and banks**, otherwise their calls fail. This stops ordinary programs and mistakes; a program that connects to a bare address is limited only to port 443 and is noticed through the traffic alarm.

`config/domains.tfvars` is the only list of foreign names:

- `everywhere`: for all environments, grouped by purpose, for example `push-messages`;
- `only`: additional names of single environments, for example a bank that is used only in Australia: `production-au = { banks = ["api.bank.example"] }`.

Enter names without `https://`, path or port. `*.example.org` permits all names below `example.org`, but not `example.org` itself. Prefer exact names: a wildcard permits more than is needed. A new name in `everywhere` takes effect after **Plan** and **Apply** of the stack `cell` in each environment. Names of AWS and our own internal names are always permitted by the module `network`.

Not in this list: Telegram and the on-call service, which are called from outside these networks ([monitoring.md](monitoring.md#channels)), and our own domain, which is in `config/common.tfvars`.

## Firewalls

There are four layers.

**1. In front of customers (AWS WAF), in this order**

| Rule | Effect |
|---|---|
| Internal pages: `/wp-admin` (except `admin-ajax.php`), `/wp-login.php`, `/xmlrpc.php` | Block |
| Host `hooks.*` with any path except the two for webhooks | Block |
| Webhooks from other addresses than `edge.webhook_source_cidrs`, if the list is filled | Block |
| More than 3,000 requests in 5 minutes from one address | Block |
| More than 100 in 5 minutes to login, checkout or AI assistant | Block |
| Lists of AWS: bad addresses, known attacks, SQL, PHP, WordPress | Block; the size rule only counts |

**2. Between servers (security groups).** Each service has its own group. Only the calls named in `stacks/cell/services.tf` are open. For example, only CRM services, RAG and prepared operations tasks reach the CRM database; WordPress does not.

| Target | Open for | Port |
|---|---|---|
| Load balancer `edge` | CloudFront | 443 |
| Load balancer `access` | VPN | 443 |
| Containers | Own load balancer, named callers | 8080 |
| Load balancer for other locations | Accounts of the other open locations through PrivateLink; nobody inside | 443 |
| Addresses of other locations | `crm-api`, `crm-web`, `crm-worker` | 443 |
| Telemetry collector | All services | 4318 |
| MariaDB | Services of this database, operations tasks, password rotation | 3306 |
| Valkey | WordPress, CRM, operations tasks | 6379 |
| Kafka | All services except the collector, VPN, operations tasks | 9098 |
| ClickHouse | Logging service, Grafana, VPN, operations tasks | 8443 |

**3. Around the data tier (network ACL).** Only addresses of the cell can connect, even if a security group is wrong.

**4. Outgoing names (DNS firewall),** see above.

The private way to DynamoDB leads only to the customer directory, not to tables of other accounts.

The functions that forward alarms to Telegram and the on-call service run outside these networks. They only call out, cannot be called from the internet and reach no server.

All connections and DNS questions are recorded for 90 days in production.

## Between locations

Production cells that are open can ask each other about customers: [common-data.md](common-data.md#private-connection). This is not a connection of networks. Each cell offers one service through AWS PrivateLink, and the other cells get a private address for it in their tier `endpoints`. Traffic stays in the network of AWS, works only from the asking to the answering side, and nothing of it is reachable from the internet. Without an entry in `customer_api_addresses` there is no connection.

The customer directory is reached through a private endpoint of AWS in each cell.

S3 is reached through a private endpoint too. Through it, data can be written only into buckets of our own organization, whatever login a program uses; reading stays open, because layers of images come from buckets of AWS.

Development and testing have fewer private endpoints. There, services call AWS through the NAT gateway, and port 443 is open for this.

## VPN

One AWS Client VPN per cell, so that support in Brazil and the Philippines and developers in Dubai and Bengaluru connect directly to the cell they need. Login is the company account with a second factor. A session ends after 8 hours. Only traffic for the cell goes through the tunnel.

| Group | Production | Development, testing |
|---|---|---|
| operations, emergency | app, data, analytics, access, endpoints | the same |
| developers | access | edge, access, analytics, data, endpoints |
| data-science | analytics, access, endpoints | the same |
| support-l2 | access (CRM) | access |

The VPN opens a path, not a door: CRM, WordPress and Grafana ask for their own login, and databases for their own password.

### Setting it up

1. In IAM Identity Center create a SAML 2.0 application "Client VPN" for each cell. ACS URL `http://127.0.0.1:35001`, audience `urn:amazon:webservices:clientvpn`. Map `Subject` to the e-mail address and `memberOf` to the groups. Terraform cannot create this mapping.
2. Save its metadata as `config/vpn-login/<account>.xml`. IAM Identity Center creates this file: it contains the addresses of the login page and the certificate that proves a login, and no private key. Do not edit it. Each environment has its own, so that a login for development is not valid in production.
3. Assign the groups to the application and deploy the cell.
4. Give users the client profile: `aws ec2 export-client-vpn-client-configuration --client-vpn-endpoint-id <output vpn_endpoint_id> --output text`.

If the VPN fails, two owners can use the login `break-glass`: [runbooks.md](runbooks.md#vpn).
