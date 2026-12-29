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
    condition     = length(aws_budgets_budget_action.stop) == (var.environment == "production" ? 0 : length(aws_budgets_budget_action.stop))
    error_message = "Production is never stopped automatically."
  }
  assert {
    condition     = tonumber(aws_budgets_budget.month.limit_amount) == var.monthly_budget_usd
    error_message = "The monthly limit is missing."
  }
}
run "refuses_wildcard_repository" {
  command = plan
  variables {
    github_repository_subject = "repo:business-rafikov/*"
  }
  expect_failures = [var.github_repository_subject]
}
