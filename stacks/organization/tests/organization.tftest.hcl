mock_provider "aws" {
  source = "./tests/mocks"
  override_data {
    target = data.aws_ssoadmin_instances.this
    values = { arns = ["arn:aws:sso:::instance/ssoins-0000000000000000"], identity_store_ids = ["d-0000000000"] }
  }
  mock_resource "aws_organizations_organization" {
    defaults = { roots = [{ id = "r-0000", arn = "arn:aws:organizations::111111111111:root/o-exampleorgid/r-0000", name = "Root", policy_types = [] }] }
  }
}
run "organization" {
  command = plan
  assert {
    condition     = toset(keys(var.accounts)) == setsubtract(toset(keys(var.common.account_ids)), ["management"])
    error_message = "Accounts here and in common.tfvars differ."
  }
  assert {
    condition     = length(distinct([for account in values(aws_organizations_account.this) : account.email])) == length(var.accounts)
    error_message = "Every AWS account needs an address of its own."
  }
  assert {
    condition     = toset(keys(local.groups)) == toset(keys(var.common.identity_groups))
    error_message = "Groups here and in common.tfvars differ."
  }
  assert {
    condition     = alltrue([for item in local.assignments : item.group != "support-l2"])
    error_message = "L2 support has no rights in AWS."
  }
  assert {
    condition     = alltrue([for item in local.assignments : item.group != "developers" || item.set != "developer" || item.account == "development"])
    error_message = "Developers change only development."
  }
  assert {
    condition     = toset([for item in local.assignments : item.account if item.set == "emulation"]) == toset(var.emulation_accounts)
    error_message = "Only accounts from config/emulators.tfvars permit emulated situations."
  }
}
run "refuses_emulation_in_foundation_accounts" {
  command = plan
  variables {
    emulation_accounts = ["backup"]
  }
  expect_failures = [var.emulation_accounts]
}
