mock_provider "aws" {
  source = "./tests/mocks"
}
run "account" {
  command = plan
  assert {
    condition     = alltrue([for role in values(local.pipeline_roles) : !strcontains(role.subject, "*")])
    error_message = "Only this exact repository may log in."
  }
  assert {
    condition     = alltrue([for role in values(local.pipeline_roles) : startswith(role.subject, "repo:${var.common.github.owner}@${var.common.github.owner_id}/${var.common.github.repository}@${var.common.github.repository_id}:")])
    error_message = "The login does not use the repository from common.github."
  }
  assert {
    condition     = length(aws_budgets_budget_action.stop) == (var.environment == "production" ? 0 : length(aws_budgets_budget_action.stop))
    error_message = "Production is never stopped automatically."
  }
  assert {
    condition     = tonumber(aws_budgets_budget.month.limit_amount) == var.monthly_budget * var.money.unit.amount * var.money.aws.rate
    error_message = "The monthly limit is missing."
  }
}
run "refuses_wildcard_repository" {
  command = plan
  variables {
    common = {
      project         = "ecom"
      domain          = "example.com"
      owner           = "platform-team"
      github          = { owner = "example-org", owner_id = "0", repository = "*", repository_id = "0" }
      organization_id = "o-exampleorgid"
      account_ids     = {}
      identity_groups = {}
    }
  }
  expect_failures = [var.common]
}
run "adaptive_alarms_keep_the_fixed_limit" {
  command = plan
  variables {
    cost_alerts = { adaptive = { months = 6 } }
  }
  assert {
    condition     = one(aws_budgets_budget.usual_month[0].auto_adjust_data[*].historical_options[0].budget_adjustment_period) == 6
    error_message = "The adaptive alarm does not use the given number of months."
  }
  assert {
    condition     = tonumber(aws_budgets_budget.month.limit_amount) == var.monthly_budget * var.money.unit.amount * var.money.aws.rate
    error_message = "The fixed limit must stay."
  }
}
run "refuses_alarms_without_the_limit" {
  command = plan
  variables {
    cost_alerts = { month_percent = [150] }
  }
  expect_failures = [var.cost_alerts]
}
run "refuses_unknown_receiver" {
  command = plan
  variables {
    contacts = {
      addresses    = { operations = "operations@example.com", finance = "finance@example.com", security = "security@example.com" }
      alarms       = { critical = ["nobody"], warning = ["operations"], business = ["operations"], cost = ["operations", "finance"], security = ["security"] }
      aws_accounts = "aws+%s@example.com"
    }
  }
  expect_failures = [var.contacts]
}
run "converts_units_to_the_currency_of_aws" {
  command = plan
  variables {
    monthly_budget  = 40
    service_budgets = { "Amazon Bedrock" = 6 }
    money           = { unit = { amount = 100, currency = "AED" }, aws = { currency = "USD", rate = 0.25 } }
  }
  assert {
    condition     = tonumber(aws_budgets_budget.month.limit_amount) == 1000 && aws_budgets_budget.month.limit_unit == "USD"
    error_message = "40 units of 100 AED are 1000 USD at a rate of 0.25."
  }
  assert {
    condition     = tonumber(aws_budgets_budget.service["Amazon Bedrock"].limit_amount) == 150
    error_message = "Limits of services are not converted."
  }
  assert {
    condition     = local.unusual_amount == 500
    error_message = "The amount of unusual costs is not converted."
  }
}
run "refuses_forgotten_rate" {
  command = plan
  variables {
    money = { unit = { amount = 1, currency = "EUR" }, aws = { currency = "USD", rate = 1 } }
  }
  expect_failures = [var.money]
}
