# The same checks as in GitHub Actions. No AWS account is needed.
ACCOUNT ?= production-eu
STACK ?= cell
TARGETS = management:organization security:security log-archive:log-archive backup:backup shared:shared \
	production-eu:account development:account shared:account production-eu:cell production-us:cell production-au:cell \
	testing:cell development:cell production-eu:grafana

.PHONY: help check static test test-all simulate costs diagrams setup

help: ## Show all commands
	@grep -hE '^[a-z-]+:.*##' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | expand -t 14

setup: ## Install the check tools into .venv
	python3 -m venv .venv
	.venv/bin/pip install --quiet --requirement scripts/requirements.txt
	@echo "Now run: source .venv/bin/activate"

check: static test-all ## Everything

static: ## Format, rules, security, scripts, workflows, references in documents
	terraform fmt -check -recursive -diff
	python3 scripts/check_common.py
	python3 scripts/check_docs.py
	python3 scripts/diagrams.py --check
	shellcheck scripts/*.sh
	scripts/test_generated_code.sh
	python3 scripts/test_alarm_channel.py
	python3 scripts/test_release.py
	python3 scripts/test_drift_report.py
	python3 scripts/test_locations.py
	python3 scripts/test_chaos.py
	actionlint
	zizmor --offline .
	checkov --config-file .checkov.yaml

test: ## Plan with simulated AWS: make test ACCOUNT=testing STACK=cell
	terraform -chdir=stacks/$(STACK) init -backend=false -input=false -lockfile=readonly > /dev/null
	python3 scripts/build_functions.py
	terraform -chdir=stacks/$(STACK) validate
	scripts/tf.sh $(ACCOUNT) $(STACK) test

test-all: ## Tests of all accounts and stacks
	@for target in $(TARGETS); do \
		echo "== $$target"; \
		$(MAKE) --no-print-directory test ACCOUNT=$${target%%:*} STACK=$${target##*:} || exit 1; \
	done

simulate: ## Check chaos/ with the program aws and moto, a simulated AWS
	test -d .venv-simulation || python3 -m venv .venv-simulation
	.venv-simulation/bin/pip install --quiet --requirement scripts/requirements-simulation.txt
	.venv-simulation/bin/python scripts/simulate_aws.py

costs: ## Calculate claude/costs-calculated.md from the public price list of AWS
	python3 scripts/costs.py

diagrams: ## Draw the pictures of README.md: claude/images/*.svg
	python3 scripts/diagrams.py
