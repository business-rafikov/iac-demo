cell          = "development"
short_name    = "dev"
second_region = "ap-southeast-1"

network = {
  cidr                  = "10.40.0.0/16"
  nat_gateway_per_zone  = false
  endpoint_zones        = 1
  all_private_endpoints = false
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = false
  # Add the names of the payment gateways and banks of this cell.
  allowed_egress_domains = ["fcm.googleapis.com", "oauth2.googleapis.com", "api.push.apple.com"]
}

vpn = {
  client_cidr        = "10.140.0.0/20"
  zones              = 1
  saml_metadata_file = "../../environments/development/vpn-saml-metadata.xml"
  group_tiers = {
    operations   = ["app", "data", "analytics", "access", "endpoints"]
    developers   = ["edge", "access", "analytics", "data", "endpoints"]
    data-science = ["analytics", "access", "endpoints"]
    support-l2   = ["access"]
    emergency    = ["app", "data", "analytics", "access", "endpoints"]
  }
}

# Quiet hours of this region, UTC.
maintenance = {
  backup_window      = "20:00-21:00"
  maintenance_window = "sun:21:30-sun:22:30"
  backup_hour        = 19
}

# Check with scripts/check-models.sh that both profiles exist in the region.
ai_models = {
  a = { model_id = "global.anthropic.claude-sonnet-4-6", hourly_token_limit = 500000 }
  b = { model_id = "global.anthropic.claude-haiku-4-5-20251001-v1:0", hourly_token_limit = 1000000 }
}

alarm_subscriptions = {
  critical = ["on-call@example.com", "operations@example.com"]
  warning  = ["operations@example.com"]
  business = ["operations@example.com", "business@example.com"]
}

# Check whether Managed Grafana is offered in this region before switching it on.
grafana_enabled = false

# Outside these hours services and databases stop.
office_hours = {
  start    = "cron(30 7 ? * MON-FRI *)"
  stop     = "cron(30 21 ? * MON-FRI *)"
  timezone = "Asia/Kolkata"
}

feature_flags = {
  new-checkout = {
    description = "Example: new checkout, first in one country"
    owner       = "ecom-team"
    remove_by   = "2027-06-30"
    enabled     = true
    countries   = []
    percent     = 100
  }
}
