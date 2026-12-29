# Tests with a simulated AWS

All tests here run on your computer, without an AWS account and without costs. There are three simulations:

| Simulation | Where it comes from | What it tests | Command |
|---|---|---|---|
| Terraform | Built into Terraform (`terraform test`, `mock_provider`) | The whole infrastructure code with the real values of each environment | `make test` |
| Stand-ins in Python | Written for this repository, `scripts/test_*.py` | Our own scripts and functions | `make static` |
| moto and the program `aws` | Open source: [moto](https://github.com/getmoto/moto), [AWS CLI](https://github.com/aws/aws-cli) | Whether the commands of `chaos/` are correct | `make simulate` |

The first two run in `make check` and in GitHub after every push. The third is started by hand after a change in `chaos/`.

## Terraform

One stack of one environment:

```bash
make test ACCOUNT=testing STACK=cell
```

The same by hand, step by step:

1. Download the official AWS provider. It contains the description of all AWS resources. `-backend=false` leaves the real state alone:

   ```bash
   terraform -chdir=stacks/cell init -backend=false -lockfile=readonly
   ```

2. Pack the function that forwards alarms:

   ```bash
   python3 scripts/build_functions.py
   ```

3. Run the tests. `scripts/tf.sh` adds the files of `config/` that belong to this environment:

   ```bash
   scripts/tf.sh testing cell test
   ```

What happens:

- `stacks/<stack>/tests/<stack>.tftest.hcl` begins with `mock_provider "aws"`. Terraform then asks this simulation instead of AWS and needs no login.
- `command = plan` calculates everything that would be created, but creates nothing.
- Values that only AWS knows, such as identifiers, are invented by Terraform. Where the provider checks the form of a value, a suitable example is in `tests/mocks/aws.tfmock.hcl`.
- `assert` compares the plan with a rule, for example that no production account is stopped by its budget. `expect_failures` checks that a wrong value is refused.

**A new test** is a new `run` block in the same file:

```hcl
run "has_databases" {
  command = plan
  assert {
    condition     = length(var.databases) > 0
    error_message = "The cell has no database."
  }
}
```

If a new resource fails with a message such as *invalid ARN*, add an example of this value to `aws.tfmock.hcl` and [copy the file to all stacks](architecture.md#identical-files).

## Stand-ins in Python

```bash
python3 scripts/test_chaos.py
```

`scripts/test_alarm_channel.py`, `scripts/test_drift_report.py` and `scripts/test_release.py` work in the same way. The principle: all calls of AWS go through one function, and the test replaces this function.

- In `chaos/` it is `run_aws` in `core.py`. The test puts the class `Cloud` in its place. It keeps an environment in memory: services, databases, network, alarms.
- Each method is the answer to one command: `ecs__stop_task` answers `aws ecs stop-task`. It changes the memory as AWS would, for example a new container after 45 seconds.
- Time is simulated too. `sleep` only moves the clock forward, so hours take a second.
- After each experiment, the test compares the environment with its first state. It also lets a call fail in the middle and presses `Ctrl+C`.

**For a new experiment** add the missing commands as methods of `Cloud`. The test finds the experiment by itself, and fails if its right or its line in [chaos-engineering.md](chaos-engineering.md#experiments) is missing.

## moto and the program aws

The stand-ins were written by the same author as the scripts, so both could contain the same mistake. Therefore two independent programs check the commands. Python 3.11 or newer is needed; the first start downloads both into `.venv-simulation`:

```bash
make simulate
```

It does two things:

1. **Every command goes to the real program `aws`**, with an address where nobody answers. `aws` checks names and forms before it connects. *Could not connect* therefore means that the command is correct.
2. **moto starts on this computer** and receives a small network with four tiers in three data centers. The experiments that cut off parts of the network run against it, and the network is compared before and after.

To try single commands yourself, start moto in one terminal:

```bash
.venv-simulation/bin/moto_server -p 5000
```

In a second one use an invented login and the address of moto, so that nothing reaches AWS:

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=eu-west-1 AWS_ENDPOINT_URL=http://127.0.0.1:5000
```

```bash
.venv-simulation/bin/aws ec2 create-vpc --cidr-block 10.50.0.0/16
```

```bash
.venv-simulation/bin/aws ec2 describe-vpcs
```

moto forgets everything when it ends. **Close the second terminal afterwards**, or `aws` keeps talking to moto. Only the network is tested with moto: it answers most calls, but does not start containers, change over databases or raise alarms by itself. In details it differs from AWS; for example, it combines several values of a filter with *and* instead of *or*.

## What no simulation shows

Missing quotas, combinations that AWS refuses, rights that are too narrow, programs that do not start, real times. These appear with the first real **Plan** and **Apply** in `development`, and with the [chaos experiments](chaos-engineering.md) afterwards.
