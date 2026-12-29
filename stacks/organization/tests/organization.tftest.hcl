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
    condition     = toset([for item in local.assignments : item.account if item.set == "chaos"]) == toset(var.chaos_accounts)
    error_message = "Only accounts from config/chaos.tfvars permit chaos experiments."
  }
}
run "rights_of_people" {
  command = plan
  assert {
    condition = alltrue([
      for document in [data.aws_iam_policy_document.no_customer_data, data.aws_iam_policy_document.emergency] :
      length(setsubtract(
        ["secretsmanager:GetSecretValue", "s3:GetObject*", "logs:GetLogEvents", "dynamodb:GetItem", "dynamodb:Scan", "ssm:StartSession", "ecs:ExecuteCommand"],
        flatten([for statement in document.statement : statement.actions if statement.effect == "Deny"])
      )) == 0
    ])
    error_message = "Customer data is closed for daily work, and for emergencies without the VPN."
  }
  assert {
    condition     = aws_backup_global_settings.this.global_settings["isCrossAccountBackupEnabled"] == "true"
    error_message = "Copies of backups into the backup account need this permission."
  }
}

run "attack_detection_cannot_be_switched_off" {
  command = plan

  assert {
    condition = alltrue([
      for statement in data.aws_iam_policy_document.everywhere.statement : length(statement.condition) == 0
      if contains(statement.actions, "guardduty:DeleteDetector")
    ])
    error_message = "Nobody may delete the detection of attacks."
  }
  assert {
    condition = one([
      for statement in data.aws_iam_policy_document.everywhere.statement : one(one(statement.condition).values)
      if contains(statement.actions, "guardduty:UpdateDetector")
    ]) == "arn:aws:iam::*:role/${var.common.project}-security-pipeline-apply"
    error_message = "Only the pipeline of the account security changes the detection of attacks."
  }
}

run "first_setup_is_possible" {
  command = plan

  assert {
    condition = anytrue(flatten([
      for statement in data.aws_iam_policy_document.everywhere.statement : [
        for condition in statement.condition : [for value in condition.values : strcontains(value, "_${var.common.project}-break-glass_")]
      ] if contains(statement.actions, "s3:PutAccountPublicAccessBlock")
    ]))
    error_message = "scripts/bootstrap.sh runs with break-glass and closes public access of an account."
  }
}

run "break_glass_raises_an_alarm" {
  command = plan
  variables {
    archive_ready = true
  }
  assert {
    condition     = strcontains(aws_cloudwatch_event_rule.break_glass[0].event_pattern, aws_ssoadmin_permission_set.this["break-glass"].name) && aws_cloudwatch_event_target.break_glass[0].arn == local.security_bus
    error_message = "A login with break-glass must reach the account security."
  }
}

run "refuses_chaos_in_foundation_accounts" {
  command = plan
  variables {
    chaos_accounts = ["backup"]
  }
  expect_failures = [var.chaos_accounts]
}
