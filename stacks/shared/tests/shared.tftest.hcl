mock_provider "aws" {
  source = "./tests/mocks"
}
run "shared" {
  command = plan
  assert {
    condition     = length(local.countries) == sum([for cell in values(var.cells) : length(cell.countries)])
    error_message = "A country belongs to two cells."
  }
  assert {
    condition     = alltrue([for repository in values(aws_ecr_repository.this) : repository.image_tag_mutability == "IMMUTABLE"])
    error_message = "Released images must not change."
  }
}
run "public_names" {
  command = plan
  assert {
    condition = alltrue([for name, document in data.aws_iam_policy_document.dns :
      local.dns_roles[name].change || !contains(flatten([for statement in document.statement : statement.actions]), "route53:ChangeResourceRecordSets")
    ])
    error_message = "The role for plans must not change names."
  }
  assert {
    condition = alltrue([for name, document in data.aws_iam_policy_document.dns_assume : length([
      for role in flatten([for statement in document.statement : [for condition in statement.condition : condition.values]]) : role if endswith(role, local.dns_roles[name].change ? "-pipeline-plan" : "-pipeline-apply")
    ]) == 0])
    error_message = "Only applying may change names."
  }
}
run "customer_directory" {
  command = plan
  assert {
    condition     = toset(keys(aws_iam_role.directory)) == toset([for name, cell in var.cells : name if length(cell.countries) > 0])
    error_message = "Only locations that serve customers use the directory."
  }
  assert {
    condition = toset(concat([var.region], [for replica in aws_dynamodb_table.directory.replica : replica.region_name])) == toset([
      for cell in values(var.cells) : var.common.regions[cell.account][0] if length(cell.countries) > 0
    ])
    error_message = "Every location needs a copy of the directory in its own region."
  }
  assert {
    condition     = length(setsubtract(keys(local.directory_keys), var.common.regions[var.account])) == 0
    error_message = "A region of the directory is missing in common.regions of this account."
  }
  assert {
    condition = alltrue([for document in values(data.aws_iam_policy_document.directory) : alltrue([
      for statement in document.statement : length(setintersection(statement.actions, ["dynamodb:Scan", "dynamodb:Query", "dynamodb:*", "dynamodb:UpdateItem"])) == 0
    ])])
    error_message = "Nobody may list customers or write other attributes."
  }
  assert {
    condition = alltrue([for name, document in data.aws_iam_policy_document.directory_assume : alltrue(flatten([
      for statement in document.statement : [for condition in statement.condition : [
        for role in condition.values : startswith(role, "arn:aws:iam::${var.common.account_ids[var.cells[name].account]}:role/${var.common.project}-${name}-crm-")
      ]]
    ]))])
    error_message = "Only the CRM of a location may take the role of this location."
  }
  assert {
    condition     = local.reports_cell == var.reports_cell
    error_message = "The reporting database belongs to reports_cell while it is open."
  }
}
run "everything_from_one_location" {
  command = plan
  variables {
    locations = { open = ["au"], still_served_by = {} }
  }
  assert {
    condition     = toset(values(local.countries)) == toset(["au"]) && local.default_cell == "au" && local.catalog_owner == "au" && local.reports_cell == "au"
    error_message = "All countries belong to the only open cell."
  }
  assert {
    condition     = toset([for role in values(local.dns_roles) : role.cell]) == toset(keys(var.cells))
    error_message = "A closed cell must still be able to remove its names in DNS."
  }
}
run "country_by_country" {
  command = plan
  variables {
    locations = { open = ["eu", "us"], still_served_by = { US = "eu" } }
  }
  assert {
    condition     = local.countries["US"] == "eu" && local.countries["CA"] == "us" && local.countries["NZ"] == "eu" && local.countries["DE"] == "eu"
    error_message = "Only countries whose customers have moved go to the new cell."
  }
}
run "refuses_a_closed_cell" {
  command = plan
  variables {
    locations = { open = ["eu"], still_served_by = { US = "au" } }
  }
  expect_failures = [var.locations]
}

run "alarms_of_common_parts" {
  command = plan
  assert {
    condition     = toset([for alarm in values(aws_cloudwatch_metric_alarm.directory) : alarm.region]) == toset(values(local.directory_regions))
    error_message = "Every copy of the directory needs alarms in its own region."
  }
  assert {
    condition     = length(module.alarm_channel) == 2 && length(aws_sns_topic_subscription.critical) == length(local.alarm_regions) * length(local.receivers.critical)
    error_message = "Alarms on common parts go to e-mail, Telegram and the on-call service."
  }
  assert {
    condition     = aws_sns_topic.drift.name == "${var.common.project}-${var.account}-drift" && toset(keys(aws_sns_topic_subscription.drift)) == toset(local.receivers.warning)
    error_message = "The role in stacks/account sends the alarm of the nightly comparison to this name, and operations receive it."
  }
  assert {
    condition     = alltrue([for template in values(aws_ecr_repository_creation_template.this) : template.lifecycle_policy == local.image_cleanup])
    error_message = "Copies of images need the same cleaning as the originals."
  }
}
