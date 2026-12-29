# CI/CD with GitHub

All repositories are hosted on GitHub; every check and delivery runs in GitHub Actions. No AWS key is stored in GitHub: AWS recognizes the workflow and gives it a login for up to an hour.

## Workflows of this repository

| Workflow | Starts | Does |
|---|---|---|
| **Check** | Every push | Format, rules, security, scripts, tests of all stacks with simulated AWS |
| **Plan** | By hand | Calculates changes, stores the plan, prints its number and checksum |
| **Apply** | By hand | Applies exactly this plan |
| **Release** | By hand | Enters a version of an application for one environment and commits it. Changes nothing in AWS |
| **Migrate** | By hand | Changes a database schema |
| **Drift** | Every night, off until it is [set up](#nightly-comparison-drift) | Reports differences between code and reality. Changes nothing |
| **Platform images** | By hand | Builds the toolbox, copies ClickHouse and the collector |
| **Image** | Called by application repositories | Builds, tests and stores an image with Podman |

**Check** needs no AWS account. How AWS is simulated and how to run the same tests by hand: [testing.md](testing.md).

## Change of the infrastructure

```mermaid
flowchart LR
  push[Commit to main] --> check[Check] --> plan[Plan] --> read{A person reads it}
  read -- number and checksum --> apply[Apply] --> watch[Watch alarms]
```

Order: `development` → `testing` → one production cell → the others. A plan becomes invalid as soon as something else has changed.

The commit goes directly to `main`, so the control takes place before **Apply**. Each account is a GitHub environment. **Approval by a second person** is a setting of the environment ("Required reviewers"); for private repositories GitHub offers it only in the Enterprise plan. Without it, agree that the person who reads the plan is not the one who wrote the change; GitHub does not enforce this.

## Release of an application

```mermaid
sequenceDiagram
  participant A as Application repository
  participant R as Image registry
  participant I as This repository
  participant C as Cell
  A->>A: Build and test with Podman
  A->>R: Push image, print digest
  I->>I: Release: check and enter the version
  I->>C: Migrate, if the schema changes
  I->>C: Plan, Apply
  C->>C: 10 % of visitors, wait 15 minutes
  C->>C: 100 %, or return on errors
```

1. The application repository calls the shared workflow:

   ```yaml
   jobs:
     image:
       permissions: { contents: read, id-token: write }
       uses: <owner>/<this repository>/.github/workflows/image.yml@main
       with:
         image: crm
         test_command: php artisan --version
         role: <output push_role_arns of the stack shared>
         registry: <account shared>.dkr.ecr.eu-west-1.amazonaws.com/ecom
   ```

   If this repository is private, permit its use under *Settings → Actions → General → Access*.
2. Its name and number are entered in `config/repositories.tfvars`, see [Which repositories may log in](#which-repositories-may-log-in).
3. Start the workflow **Release**: application, environment `development`, purpose *service*, and the printed version (`sha256:…`). It is the fingerprint of the exact image; a name such as `latest` is refused.
4. **Plan** and **Apply** the stack `cell` of this environment, then check the application.
5. Repeat **Release**, **Plan**, **Apply** for `testing`, then for one production account after the other. Leave the version empty: it is taken from the environment before.

If tables change, start **Release** with the purpose *migration* first, then **Plan**, **Apply** and **Migrate**. After that, start it again with the purpose *service*. A migration must fit the old and the new version, because both run at the same time.

`wordpress-web` and `mobile-api` get the canary step: 10 % of the visitors use the new version for 15 minutes in production (`edge.canary_percent` and `edge.bake_minutes`), and alarms bring the old version back. Other services are replaced one after another; a version that does not become healthy is returned.

**What Release checks:**

- The image exists in the registry and has no critical weaknesses. For ClickHouse and the collector, whose makers have to repair them, and for a return to an earlier version it only warns.
- No environment is skipped: `testing` accepts what is entered for `development`, production what is entered for `testing`. It compares the files, not the servers. It cannot see whether **Apply** has run or whether anybody has tested the version.
- The commit carries the name of the person who started the workflow. It starts **Check**, because GitHub does not do so after a commit of a workflow.

The versions are in `config/environments/<account>/releases.tfvars.json`. They can still be edited by hand if GitHub Actions does not work; then nobody checks the order.

**Return to the previous version:** start **Release** with the earlier version (`sha256:…`), which is in the history of this file, then **Plan** and **Apply**. Every version that the environment had before is accepted. In an emergency: [runbooks.md](runbooks.md#service).

## Features by region and country

A release brings code to the servers; a **feature flag** switches it on. All flags are in `config/feature-flags.tfvars`, with the environments that have them:

```hcl
new-checkout = {
  description = "New checkout"
  owner       = "ecom-team"
  remove_by   = "2027-06-30"
  environments = {
    development   = { percent = 100 }
    testing       = { percent = 100 }
    production-au = { percent = 10, countries = ["NZ"] }
  }
}
```

An environment that is not listed does not have the feature. Without `countries` it applies to all countries of the environment. A change takes effect only where the stack `cell` is applied. Suggested order: New Zealand 10 % → 100 % → Australia → the other cells. New values spread over 20 minutes in production and return by themselves if more than 1 % of the answers to customers are server errors during these minutes and the 10 after them. Old sets of flags stay in AppConfig, because the return needs them. The application reads flags through AWS AppConfig and evaluates country and percentage; the country arrives in the header `CloudFront-Viewer-Country`.

Mobile apps can be released step by step in Google Play and the App Store as well; that happens in the repositories of the apps.

## Which repositories may log in

AWS stores no key for GitHub. It compares who is asking with two settings:

| Setting | Repository | May |
|---|---|---|
| `common.github` in `config/common.tfvars` | The one with this configuration | Plan, apply, migrate, push `infrastructure_images` |
| `pushers` in `config/repositories.tfvars` | Each application | Push only its own images |

- **The repository is entered only once.** The code contains no name of a repository; all stacks and the tag `Repository` read this value.
- **Names and numbers are both necessary.** A name can be given up and registered by somebody else, the number stays unique. Wildcards are refused.
- **The values are not secret:** knowing them gives no access.
- **The committed values are examples** with the number 0. No repository has it, and `scripts/tf.sh` refuses to plan until they are replaced.
- **Moving or renaming the repository** ends its access. *Before* the move, enter the new values and apply the stack `account` in every account and `shared` in `shared`. The old repository loses its access with each apply, so these last applies are done by hand with `break-glass`: [access-control.md](access-control.md#people).

## Settings in GitHub

1. Environments: one for each account, with the same name (`development`, `testing`, `production-eu`, …). Permit only the branch `main`. Add required reviewers where the plan of GitHub offers it.
2. Variables: `REGISTRY` and `PUSH_ROLE` for platform images; `DRIFT_TARGETS` for the [nightly comparison](#nightly-comparison-drift).
3. No secrets are needed.
4. **Release** commits to `main` with the permission of the workflow. If you protect the branch, allow GitHub Actions to push there.
5. Everybody with write access uses a second factor.

## Nightly comparison (Drift)

**Drift** compares the code on `main` with AWS and finds changes that somebody made by hand. It uses the role `plan`, which only reads, and `terraform plan -detailed-exitcode`. Without the variable `DRIFT_TARGETS` its job is skipped.

| Setting | Place | Value |
|---|---|---|
| What is compared | *Settings → Secrets and variables → Actions → Variables*, repository variable `DRIFT_TARGETS` | List of accounts and stacks, see below |
| Time | `cron` in `.github/workflows/drift.yml` | 03:17 UTC every night; GitHub may start later |
| Longest duration | `timeout-minutes` in the same file | 30 minutes for each stack |

**Switch it on** after the first deployment. `account` and `shared` have to be applied in the account `shared`, because the alarm is sent from there. Add an account and stack only after its first **Apply**, because everything that does not exist yet counts as a difference:

```json
[
  {"account": "production-eu", "stack": "cell"},
  {"account": "production-eu", "stack": "account"},
  {"account": "shared", "stack": "shared"}
]
```

The names are those of the folders in `config/environments/` and `stacks/`. The stack `grafana` cannot be compared this way, because it is reachable only through the VPN. To try it at once: *Actions → Drift → Run workflow* on `main`. **Switch it off** by deleting the variable.

**Result.** Each stack is a job of its own:

| Job | Meaning | What to do |
|---|---|---|
| Green | No differences | Nothing |
| Red in the step *Differences between code and AWS* | The step *Compare* lists them | Bring the change into the code, or restore the setting with **Plan** and **Apply** |
| Red in another step | The comparison itself failed | Read the error in the log |

**Alarm.** After a red comparison the job *Send the alarm* sends one message for the whole run: by e-mail to the receivers of `warning` in `config/contacts.tfvars`, and to the Telegram group for production without sound. It begins with `ALL ACCOUNTS`, names each environment that differs or could not be compared, and is repeated every night until the difference is gone. The on-call service gets nothing. The job uses the role `report`, which can only send this alarm; the role `plan` still only reads. First steps: [runbooks.md](runbooks.md#drift).

**Limits:**

- A run that does not start raises no alarm, and neither does a failure of the job *Send the alarm*. Look at the list of runs from time to time.
- A commit that is not applied yet is a difference too.
- Resources created outside Terraform are not found; CloudTrail and Config record them. Values that the code ignores on purpose, such as the number of running containers, are not compared.
- In development and testing, services stop outside office hours by setting their limits to 0. A run at such a time, for example at the weekend, shows this as a difference.
- In a public repository GitHub stops schedules after 60 days without activity. Switch the workflow on again under *Actions*.
