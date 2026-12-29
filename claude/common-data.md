# Data common to all locations

Every location has its own CRM database, and customers stay in one of them. Three small additions connect the locations without mixing their customers:

| Part | Answers | Where | Contains |
|---|---|---|---|
| [Reporting database](#reporting-database) | "How much did all locations sell?" | One MariaDB server in Ireland | Totals only |
| [Customer directory](#customer-directory) | "Where is this customer at home?" | DynamoDB table, a copy in every location | Number or hash, name of the location, time |
| [Private connection](#private-connection) | "What does Ireland know about this customer?" | Between the CRMs | Nothing is stored |

![A customer from Ireland opens the shop in Virginia: the CRM looks in its own database, then in the directory, then asks the CRM in Ireland over a private connection](images/customer-request.svg)

The infrastructure is in this repository. The CRM has to be extended to use it: [Task of the CRM](#task-of-the-crm). Until then the locations work separately, as before.

## Reporting database

- Every location calculates its totals, for example sales, orders and returns by day, country and product, and its jobs (`crm-jobs`) write them as files into a bucket of the account `shared`, at least once an hour. A location can write only into its own folder and cannot read the folders of others.
- The jobs of the CRM in Ireland read the files and enter them into the database `reports`.
- The central office opens a dashboard in the CRM of Ireland (`crm.internal.eu.<domain>`, through the VPN). It only reads this database and never asks the other locations.

**Why in the Irish cell and not in the account `shared`?** Everything that uses the database is in Ireland: the jobs that fill it, the CRM with the dashboard, the VPN of the staff. In `shared` it would need a network, a VPN and administration of its own, for more money and without a benefit. It is still a separate server, so heavy reports do not slow down the shop.

- **If Ireland fails,** the dashboard fails too. Shops in other locations go on. Their files wait in the bucket for up to 90 days.
- `reports_cell` in `config/cells.tfvars` names the location. If it is closed, the first open one takes over with an empty database: let every location send all its totals again. Production databases are protected against deletion; the old one is removed by hand.
- Development and testing have a small database of the same kind. Their totals go into their own files bucket.

**Groups that are too small can point to a person,** for example one order in a small country. Combine groups with fewer than about 10 customers.

## Customer directory

An entry has three fields: `id`, `location`, `changed_at`. `id` is one of:

| Form | Used for |
|---|---|
| `customer#<UUID>` | Links, orders, messages of other systems |
| `email#<hash>` | Login, and registration: is this address known elsewhere? |

- **The hash uses a secret key** (HMAC-SHA-256 of the address in lower case without spaces). Without the key nobody can test whether an address is in the directory.
- AWS refuses to store any other field. Nobody can list the table; a program can only ask for one entry.
- Every location asks its own copy, in a few milliseconds and also when Ireland is down. A change reaches the others usually within a second or two.
- It can be created again from the three CRM databases, and AWS can return to any moment of the last 35 days.
- Names of customers, addresses and orders are never here. A UUID and a hash are still personal data under the GDPR, because they belong to one person: name the directory in the record of processing.

## Private connection

The CRM of one location may ask the CRM of another. It never reaches the other database.

1. `crm-api`, `crm-web` or `crm-worker` calls `https://customers.<cell>.<domain>`. This name exists only inside the network and leads to a private address (AWS PrivateLink). The request never uses the internet.
2. In the home location a load balancer passes it to the service `crm-locations`. This service only reads and is separate from `crm-api`, so questions from outside cannot slow down the shop.
3. It checks the signature and the reason, returns only the necessary fields, and writes who asked for whom into the Kafka topic `platform.audit`.

| Protection | How |
|---|---|
| Who can connect | Only the AWS accounts of the other open locations |
| What they reach | One port of one service. Networks stay separate; a location cannot reach servers of another one |
| Who can ask inside a location | Only the three services above |
| Rights in the database | A user that can only read |
| Encryption | TLS with the certificate of the home location |
| Alarms | Too many questions, failed questions, no healthy containers |

**Time:** a question takes about 0.1 s between Virginia and Ireland and about 0.3 s between Sydney and Ireland. These are typical distances, not measurements. Ask once per visit, never on every page.

**Law:** the answer is a transfer of personal data to another country, even if nothing is stored there. Have it checked before you switch it on, together with the access of support ([decisions.md](decisions.md#open-points-for-the-owner)).

Development and testing are not connected to anything.

### Switching it on

Each production cell offers a private address after its first deployment. The others need it once:

1. Deploy the stack `shared`, then the cells.
2. Read the address of each cell, with `CELL` for example `production-eu`:

   ```bash
   scripts/tf.sh CELL cell output customer_api_address
   ```

3. Enter all of them in `customer_api_addresses` in `config/cells.tfvars`.
4. Write the same keys into the secret `<project>-<cell>/external/locations` of every open location: one for the hash and one for each location that signs. A changed hash key makes all `email#` entries useless; they must then be written anew.
5. **Plan** and **Apply** the stack `cell` in every production account.

**Closing a location:** first remove its address and apply the other cells, then apply the closed one. AWS does not remove a connection that is still used.

## Task of the CRM

Each container gets these settings:

| Variable | In | Contents |
|---|---|---|
| `DIRECTORY_TABLE`, `DIRECTORY_ROLE_ARN` | `crm-api`, `crm-web`, `crm-worker` | Table, and the role to take before asking it. Missing in development and testing |
| `LOCATION_APIS` | the same | Addresses of the other locations as JSON: `{"eu":"https://customers.eu.<domain>"}`; `{}` without connections |
| `LOCATION_KEYS` | the same and `crm-locations` | Secret with the keys for hash and signature |
| `REPORTS_EXCHANGE_BUCKET`, `REPORTS_EXCHANGE_PREFIX` | `crm-jobs` | Where to write own totals |
| `REPORTS_DATABASE_CREDENTIALS` | `crm-jobs`, `crm-web` | Only where the reporting database is; `crm-web` can only read |

What has to be programmed:

1. **UUIDs** for customers, orders, payments and tickets.
2. **Registration:** ask the directory first. If the address belongs to another location, send the customer there. Then write both entries. Two registrations at the same second in two locations are not prevented by AWS: a daily job looks for them.
3. **Login:** own database, then directory. A customer of another location is sent to `<cell>.<domain>` and logs in there. Passwords are never passed on.
4. **Writing only at home.** Orders and changes of a customer are made in the home location. The others show data and keep no copy, also not in the cache.
5. **Time limit** of 2 seconds. Without an answer say "temporarily unavailable" and never "customer not found", otherwise people register twice.
6. **Command `locations`** of the image: the service that answers other locations on port 8080, with `/healthz`.
7. **Deletion:** a deleted customer is also removed from the directory.
8. **Totals:** command `migrate reports` for the tables; the same file sent twice must not count twice. Agree on one currency for comparisons (keep the original amount and the rate too), one time zone (UTC), common product numbers and one meaning of "return" and "revenue".
9. **Metrics** for the alarms: [monitoring.md](monitoring.md#contract-with-the-applications).
