# Locations: one or three

Customers are served from three locations: Ireland, Virginia and Sydney. All of them can also be served from one, for example to start cheaply. One command changes the configuration, and another one changes it back. **Customer data does not move with it.**

## The command

Everything from Ireland, also the environment `development`:

```bash
scripts/locations.py single eu --with-development
```

Back to three locations:

```bash
scripts/locations.py all
```

| Command | Effect |
|---|---|
| `status` | Shows which country is served where |
| `single <cell>` | All countries go to one location: `eu`, `us` or `au` |
| `all` | Each country goes to its own location |
| `open <cell> [countries]` | Opens one more location, on request only for some of its countries |
| `development <region>` | Moves only `development`, for example back with `ap-south-1` |

`--dry-run` shows the changes and writes nothing. The command changes only files in `config/`. AWS changes after a commit, **Plan** and **Apply**; the command prints for which stacks.

As soon as real account numbers are entered, the command refuses until you add `--confirmed`. This is your statement that the customers have been moved, or that there are none.

## What one location means

| Subject | Effect |
|---|---|
| Accounts | Build only the open production account. Leave out the stacks `cell` and `grafana` of the others |
| Response times | Longer for distant customers. Pages, images and videos from the cache stay close to everybody |
| Availability | If the region fails, all sales stop. The goal of 99.99 % becomes harder to reach |
| Law | Personal data of all countries is stored in one area. **Have this checked before the start** |
| Size | One cell carries all visitors. Check `max` of the services, `database_max_connections` and the token limits before a sales peak: [autoscaling.md](autoscaling.md) |
| Banks | Names that only `production-us` or `production-au` may call under `only` in `config/domains.tfvars` are needed in the open cell too |
| Catalog, reports and all other countries | Belong to the open cell if `eu` is closed |

**Costs**, roughly, for all environments per month, if one cell has the traffic of three:

| | Three locations | One location |
|---|---:|---:|
| Quiet start | $15,900 | $7,000 |
| Busy month | $22,600 | $12,700 |

The one cell then costs up to about $10,800 in a busy month and exceeds its limit of 5,000 units: adapt `config/budgets.tfvars`. These numbers are estimated by hand from [costs-calculated.md](costs-calculated.md). `make costs` calculates only the open locations, but with the traffic of one cell each.

**Not in the one location**, even then:

- Copies of backups in a second region, for example Frankfurt. They are needed if the first region fails.
- Certificates and firewalls of CloudFront in Virginia (`us-east-1`), as AWS demands. They contain no customer data.
- CloudFront, which answers from locations worldwide.
- Copies of container images in the regions of closed cells. They cost little and make a later return possible at once.
- If you choose `us` or `au`: supporting accounts and `testing` stay in Ireland.

## Development

A region cannot be changed for something that exists: it is removed and built anew. The easiest moment is therefore **before the first setup**. Otherwise:

1. Save what is needed; everything in `development` is lost.
2. Remove the stacks `cell` and `account` in the old region ([README.md](../README.md#removing)), then the bucket with their state.
3. Run the command with `--confirmed`, commit it.
4. **Apply** `organization` in `management`, which permits the new region, and `security`.
5. Set up `development` again from step 3 of the [setup](../README.md#3-other-accounts).

In Ireland the developers in Bengaluru notice longer response times, and the servers cost slightly more or less than in Mumbai.

## From one location to three

### What happens to customers

Each location has databases of its own, and nothing copies customers between them. If only the countries were switched and the CRM did not use the [customer directory](common-data.md#customer-directory), a customer from the US would arrive at `us.<domain>`, where the account does not exist: the login fails and earlier orders are missing. Nothing is deleted. The data is still in Ireland, and `eu.<domain>` still opens the old account. But a customer who registers again has two accounts.

There are two ways to avoid this:

| Way | How | When |
|---|---|---|
| **By country** | All customers of a country move first, then the country switches. The steps are below | Always possible |
| **One by one** | The country switches first. New customers register in the new location. The directory sends each old customer to Ireland until the account has been moved; then only the directory entry changes | Only when the CRM uses the directory and the [private connection](common-data.md) is on. No pause for a whole country; old customers have longer response times until they move |

### Prepare from the first day

These points belong to the applications. They cost little at the beginning and much later:

- **Numbers that are unique worldwide** for customers, orders, payments and tickets, for example UUIDs. Simple counters give the same number in two locations.
- **The country** of each customer and the location in charge are stored with the account.
- **Export and import** of one customer with everything that belongs to them, in the CRM and WordPress.
- **Passwords** are stored so that both locations can check them: the same method, no secret that exists in one location only.

### Move a country

Example: Canada first, then the US. Try everything in `testing` with invented customers before.

1. **Build** the cell `us` as in the [setup](../README.md#7-testing-then-production), with quotas, chaos experiments, payment gateways and banks. It receives no visitors yet. Test it at `us.<domain>`.
2. **Copy the catalog** to the new cell: products, prices, images, videos.
3. **Copy the customers** of Canada, while they go on buying in Ireland:

   | Data | Remark |
   |---|---|
   | Accounts, addresses, consents | With the time of each consent |
   | Orders, invoices, returns, reviews | Including open orders |
   | Conversations with the helpdesk | The search index of RAG is built anew |
   | Files of customers in S3 | With the same names |
   | Saved cards | Only a token of the gateway is stored. Ask the gateway whether it is valid for the new contract; otherwise customers enter the card again |

4. **Compare** numbers of accounts and orders and the sums of payments on both sides.
5. **Pause** in a quiet hour: accounts of Canada in Ireland become read-only. Wait until open payments, webhooks and scheduled jobs are finished. Copy the last changes and compare again.
6. **Switch** the country and apply the stack `shared`:

   ```bash
   scripts/locations.py open us CA --confirmed
   ```

   The US still goes to Ireland. The app notices the change within an hour, a browser within 5 minutes.
7. **Redirect** old addresses: the application in Ireland sends customers from Canada with bookmarks at `eu.<domain>` to `us.<domain>`. Webhooks for old payments still arrive in Ireland and have to be passed on.
8. **Watch** logins, orders and payments for some days. Customers log in once again, because sessions are not copied. Carts are lost unless the application copies them.
9. **Change the directory:** the entries of the moved customers get the new location, if the directory is used.
10. **Delete** the old copy in Ireland after the legal time for keeping invoices. Until then only a few people can read it. Locked backups end by themselves after their time.

Then the same for the US, without a list of countries, which opens the whole location:

```bash
scripts/locations.py open us --confirmed
```

**Way back:** until step 6 nothing has changed for customers. After it, orders exist in the new location: copy them back before you switch back. Switching alone would hide them.

### From three locations to one

The same in the opposite direction: copy the customers of each country to the remaining location, compare, pause, switch with `single <cell> --confirmed`, watch. Remove the private address of the closed cell: [common-data.md](common-data.md#switching-it-on). The closed cell stays reachable at its own address and costs the same until it is removed.

## How it works

`config/locations.tfvars` contains the open cells and the countries that still wait for their move. The table of countries in `config/cells.tfvars` stays the same. The router in the stack `shared` combines both. Terraform refuses a closed cell for a country, and `scripts/test_locations.py` tests the command in both directions.
