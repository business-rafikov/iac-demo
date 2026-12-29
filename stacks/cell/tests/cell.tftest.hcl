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
    error_message = "Sizes are missing or superfluous in config/environments/."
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
    condition     = try(local.services["crm-locations"].dns, null) == null
    error_message = "The network load balancer cannot speak to a port that expects certificates of Service Connect."
  }
  assert {
    condition     = var.environment != "production" || (var.protected && var.office_hours == null)
    error_message = "Production is protected and never stops."
  }
  assert {
    condition     = length(aws_ecs_task_definition.task) == 2 * length(local.databases) + 1
    error_message = "A migration and a bootstrap for each database and the toolbox are expected."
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
    ai = {
      models              = { a = "example.model-a", b = "example.model-b" }
      areas               = { production-eu = "global", production-us = "global", production-au = "global", development = "global", testing = "global" }
      hourly_token_limits = { production = { a = 1, b = 1 }, other = { a = 1, b = 1 } }
    }
  }
  expect_failures = [var.ai]
}

run "adds_domains_only_where_they_belong" {
  command = plan
  variables {
    account = "testing"
    cell    = "testing"
    region  = "eu-west-1"
    allowed_domains = {
      everywhere = { push = ["push.example.org"] }
      only       = { testing = { bank = ["*.bank.example.org"] }, production-us = { bank = ["us-bank.example.org"] } }
    }
  }
  assert {
    condition     = local.allowed_domains == tolist(["*.bank.example.org", "push.example.org"])
    error_message = "An environment gets the common names and its own, nothing else."
  }
}

run "refuses_addresses_instead_of_domains" {
  command = plan
  variables {
    allowed_domains = { everywhere = { bank = ["https://bank.example.org/api"] } }
  }
  expect_failures = [var.allowed_domains]
}

run "tries_another_model_in_one_environment" {
  command = plan
  variables {
    account     = "testing"
    cell        = "testing"
    region      = "eu-west-1"
    environment = "testing"
    ai = {
      models              = { a = "example.model-a", b = "example.model-b" }
      only                = { testing = { a = "example.new-model" }, development = { b = "example.other" } }
      areas               = { testing = "eu" }
      hourly_token_limits = { production = { a = 9, b = 9 }, other = { a = 1, b = 2 } }
    }
    public_access = false
  }
  assert {
    condition     = local.ai_models["a"].id == "eu.example.new-model" && local.ai_models["b"].id == "eu.example.model-b" && local.ai_models["b"].hourly_token_limit == 2
    error_message = "Models, area or limit of the environment are wrong."
  }
}

run "refuses_overlapping_networks" {
  command = plan
  variables {
    networks = {
      production-eu = { servers = "10.10.0.0/16", vpn_clients = "10.110.0.0/20" }
      production-us = { servers = "10.10.0.0/16", vpn_clients = "10.120.0.0/20" }
      production-au = { servers = "10.30.0.0/16", vpn_clients = "10.130.0.0/20" }
      development   = { servers = "10.40.0.0/16", vpn_clients = "10.140.0.0/20" }
      testing       = { servers = "10.50.0.0/16", vpn_clients = "10.150.0.0/20" }
    }
  }
  expect_failures = [var.networks]
}

run "three_connected_locations" {
  command = plan
  variables {
    account     = "production-us"
    region      = "us-east-1"
    environment = "production"
    cell        = "us"
    locations   = { open = ["eu", "us", "au"], still_served_by = {} }
    customer_api_addresses = {
      eu = "com.amazonaws.vpce.eu-west-1.vpce-svc-00000000000000001"
      us = "com.amazonaws.vpce.us-east-1.vpce-svc-00000000000000002"
    }
  }
  assert {
    condition     = keys(aws_vpc_endpoint.other_locations) == ["eu"] && aws_vpc_endpoint.other_locations["eu"].service_region == "eu-west-1"
    error_message = "A location connects to others whose address is known, never to itself."
  }
  assert {
    condition = toset(aws_vpc_endpoint_service.customer_api[0].allowed_principals) == toset([
      for account in ["production-eu", "production-au"] : "arn:aws:iam::${var.common.account_ids[account]}:root"
    ])
    error_message = "Only the other open locations may connect."
  }
  assert {
    condition     = aws_lb.customer_api[0].internal && toset(keys(aws_vpc_security_group_ingress_rule.other_locations)) == toset(["crm-api", "crm-web", "crm-worker"])
    error_message = "The connection is private and only for the CRM."
  }
  assert {
    condition     = !contains(keys(local.databases), "reports") && local.reports_exchange.prefix == "us/"
    error_message = "This location only sends its totals."
  }
  assert {
    condition     = local.databases["crm"].users["crm_locations"].grants == ["SELECT ON `crm`.*"]
    error_message = "Answers to other locations only read."
  }
}

run "one_location_has_no_connections" {
  command = plan
  variables {
    account     = "production-us"
    region      = "us-east-1"
    environment = "production"
    cell        = "us"
    locations   = { open = ["us"], still_served_by = {} }
    customer_api_addresses = {
      eu = "com.amazonaws.vpce.eu-west-1.vpce-svc-00000000000000001"
    }
  }
  assert {
    condition     = length(aws_vpc_endpoint.other_locations) == 0 && length(aws_vpc_endpoint_service.customer_api) == 0
    error_message = "Nobody else is there."
  }
  assert {
    condition     = contains(keys(local.databases), "reports")
    error_message = "The only location has the reporting database."
  }
}

run "refuses_an_address_of_another_region" {
  command = plan
  variables {
    customer_api_addresses = { eu = "com.amazonaws.vpce.us-east-1.vpce-svc-00000000000000001" }
  }
  expect_failures = [var.customer_api_addresses]
}

run "alarms_know_working_hours" {
  command = plan
  assert {
    condition     = contains([for group in yamldecode(module.observability.alert_rules).groups : group.name], "telemetry") == (var.office_hours == null)
    error_message = "Missing measurements are an alarm only where services never stop."
  }
  assert {
    condition     = length(module.service["crm-scheduler"].office_hours) == (var.office_hours == null ? 0 : 2)
    error_message = "Outside working hours the scheduler stops together with its database."
  }
}

run "no_data_into_foreign_buckets" {
  command = plan
  assert {
    condition = alltrue([for statement in module.network.s3_endpoint_statements :
      toset(statement.actions) == toset(["s3:GetObject"]) || anytrue([for condition in statement.condition : condition.variable == "aws:ResourceOrgID" && condition.values == tolist([var.common.organization_id])])
    ])
    error_message = "Only reading may leave the organization."
  }
  assert {
    condition     = var.network.all_private_endpoints || var.grafana_enabled == false || length(module.observability.grafana_ways_to_aws) == 1
    error_message = "Without private endpoints Grafana needs the way through NAT to metrics and logs."
  }
  assert {
    condition     = !var.network.all_private_endpoints || length(module.observability.grafana_ways_to_aws) == 0
    error_message = "With private endpoints Grafana needs no way to the internet."
  }
  assert {
    condition     = alltrue([for policy in values(module.edge.shared_policies) : policy.cookies == "none" && policy.headers == toset(["Host"])])
    error_message = "Answers shared between visitors must be requested without cookies and login."
  }
}
