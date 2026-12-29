# Plans the whole cell with simulated AWS and checks the rules that must never break.
# Run for every account: scripts/tf.sh <account> cell test
mock_provider "aws" {
  source = "./tests/mocks"
}
mock_provider "aws" {
  alias  = "dns"
  source = "./tests/mocks"
}
mock_provider "random" {}

run "cell" {
  command = plan

  assert {
    condition     = alltrue([for lb in values(aws_lb.this) : lb.internal])
    error_message = "No load balancer may have a public address."
  }
  assert {
    condition     = alltrue([for sender in values(output.alarm_senders) : startswith(sender, "${upper(var.account)} ")])
    error_message = "Alarms must begin with the environment."
  }
  assert {
    condition     = contains(keys(local.channels), "on-call") == (var.environment == "production")
    error_message = "Only production wakes the on-call person."
  }
  assert {
    condition     = alltrue([for name, channel in local.channels : channel.levels == ["critical"] if name == "on-call"])
    error_message = "The on-call service receives only critical alarms."
  }
  assert {
    condition = alltrue([
      for name, service in local.services :
      try(service.exposure, null) != "edge" || contains(["wordpress-web", "wordpress-webhooks", "crm-webhooks", "mobile-api"], name)
    ])
    error_message = "Only the website, the mobile API and webhooks may be reachable by customers."
  }
  assert {
    condition     = local.services["crm-web"].exposure == "access" && local.services["wordpress-admin"].exposure == "access"
    error_message = "Internal UIs are reachable only through the VPN."
  }
  assert {
    condition     = toset(local.service_names) == toset(keys(local.services))
    error_message = "service_names and the table of services differ."
  }
  assert {
    condition     = toset(keys(var.services)) == toset(keys(local.services))
    error_message = "Sizes are missing or superfluous in environments/."
  }
  assert {
    condition     = var.services["crm-scheduler"].max == 1 && local.services["crm-scheduler"].single
    error_message = "Two schedulers would start every job twice."
  }
  assert {
    condition     = alltrue([for call in values(local.calls) : try(local.services[call.target].dns, null) != null])
    error_message = "A called service needs an internal name."
  }
  assert {
    condition     = var.environment != "production" || (var.protected && var.office_hours == null)
    error_message = "Production is protected and never stops."
  }
  assert {
    condition     = length(aws_ecs_task_definition.task) == 7
    error_message = "Three migrations, three bootstraps and the toolbox are expected."
  }
  assert {
    condition     = alltrue([for group, tiers in var.vpn.group_tiers : group != "support-l2" || tiers == tolist(["access"])])
    error_message = "L2 support reaches only UIs."
  }
}

run "refuses_unknown_public_site" {
  command = plan
  variables {
    environment   = "testing"
    public_access = true
  }
  expect_failures = [var.public_access]
}

run "refuses_models_outside_the_legal_area" {
  command = plan
  variables {
    environment = "production"
    ai_models = {
      a = { model_id = "global.example.model", hourly_token_limit = 1 }
      b = { model_id = "global.example.model", hourly_token_limit = 1 }
    }
  }
  expect_failures = [var.ai_models]
}
