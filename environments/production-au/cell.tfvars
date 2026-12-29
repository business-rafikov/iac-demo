cell          = "au"
short_name    = "au"
second_region = "ap-southeast-4"

network = {
  cidr                  = "10.30.0.0/16"
  nat_gateway_per_zone  = true
  endpoint_zones        = 3
  all_private_endpoints = true
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = true
  # Add the names of the payment gateways and banks of this cell.
  allowed_egress_domains = ["fcm.googleapis.com", "oauth2.googleapis.com", "api.push.apple.com"]
}

vpn = {
  client_cidr        = "10.130.0.0/20"
  zones              = 2
  saml_metadata_file = "../../environments/production-au/vpn-saml-metadata.xml"
  group_tiers = {
    operations   = ["app", "data", "analytics", "access", "endpoints"]
    developers   = ["access"]
    data-science = ["analytics", "access", "endpoints"]
    support-l2   = ["access"]
    emergency    = ["app", "data", "analytics", "access", "endpoints"]
  }
}

# Quiet hours of this region, UTC.
maintenance = {
  backup_window      = "15:00-16:00"
  maintenance_window = "sun:16:30-sun:17:30"
  backup_hour        = 16
}

# Check with scripts/check-models.sh that both profiles exist in the region.
ai_models = {
  a = { model_id = "au.anthropic.claude-sonnet-4-6", hourly_token_limit = 5000000 }
  b = { model_id = "au.anthropic.claude-haiku-4-5-20251001-v1:0", hourly_token_limit = 10000000 }
}

alarm_subscriptions = {
  critical = ["on-call@example.com", "operations@example.com"]
  warning  = ["operations@example.com"]
  business = ["operations@example.com", "business@example.com"]
}

feature_flags = {
  new-checkout = {
    description = "Example: new checkout, first in one country"
    owner       = "ecom-team"
    remove_by   = "2027-06-30"
    enabled     = false
    countries   = []
    percent     = 0
  }
}

# Smaller market: no read replica (RAG reads from the primary) and less space for logs.
databases = {
  crm        = { instance_class = "db.r7g.large", storage_gb = 200, max_storage_gb = 1000, multi_az = true, replica_count = 0 }
  wordpress  = { instance_class = "db.m7g.large", storage_gb = 100, max_storage_gb = 400, multi_az = true, replica_count = 0 }
  evaluation = { instance_class = "db.t4g.medium", storage_gb = 50, max_storage_gb = 200, multi_az = true, replica_count = 0 }
}

clickhouse = {
  data_nodes           = 2
  data_instance_type   = "r7g.large"
  keeper_instance_type = "t4g.small"
  data_storage_gb      = 250
  data_retention_days  = 90
}
