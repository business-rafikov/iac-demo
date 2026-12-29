# Sizes of all production cells. A cell with other needs overrides single values in its own
# cell.tfvars. Costs: claude/costs.md, calculated by scripts/costs.py from these values.
public_access            = true
protected                = true
log_retention_days       = 90
database_max_connections = 600

services = {
  wordpress-web      = { cpu = 1024, memory = 2048, min = 3, max = 30 }
  wordpress-admin    = { cpu = 512, memory = 1024, min = 2, max = 4 }
  wordpress-webhooks = { cpu = 512, memory = 1024, min = 3, max = 10 }
  crm-web            = { cpu = 1024, memory = 2048, min = 2, max = 6 }
  crm-api            = { cpu = 1024, memory = 2048, min = 3, max = 20 }
  crm-webhooks       = { cpu = 512, memory = 1024, min = 3, max = 10 }
  crm-worker         = { cpu = 1024, memory = 2048, min = 2, max = 10 }
  crm-scheduler      = { cpu = 256, memory = 512, min = 1, max = 1 }
  crm-jobs           = { cpu = 1024, memory = 2048, min = 2, max = 12 }
  crm-locations      = { cpu = 256, memory = 512, min = 2, max = 4 }
  mobile-api         = { cpu = 512, memory = 1024, min = 3, max = 20 }
  rag-agent          = { cpu = 1024, memory = 2048, min = 3, max = 12 }
  evaluation         = { cpu = 512, memory = 1024, min = 1, max = 2 }
  logging            = { cpu = 512, memory = 1024, min = 3, max = 10 }
  otel-collector     = { cpu = 512, memory = 1024, min = 2, max = 6 }
}

databases = {
  crm        = { instance_class = "db.r7g.large", storage_gb = 200, max_storage_gb = 1000, multi_az = true, replica_count = 1 }
  wordpress  = { instance_class = "db.m7g.large", storage_gb = 100, max_storage_gb = 400, multi_az = true, replica_count = 0 }
  evaluation = { instance_class = "db.t4g.medium", storage_gb = 50, max_storage_gb = 200, multi_az = true, replica_count = 0 }
  # Only in the cell reports_cell of config/cells.tfvars.
  reports = { instance_class = "db.t4g.medium", storage_gb = 50, max_storage_gb = 200, multi_az = true, replica_count = 0 }
}

cache = { node_type = "cache.m7g.large", nodes = 2 }

kafka = { instance_type = "kafka.m7g.large", storage_gb = 200, max_storage_gb = 1000, retention_hours = 168 }

clickhouse = {
  data_nodes           = 2
  data_instance_type   = "r7g.large"
  keeper_instance_type = "t4g.small"
  data_storage_gb      = 500
  data_retention_days  = 90
}

# The entry for customers: CloudFront, the worldwide network of AWS that keeps copies of pages
# and pictures close to visitors, and the careful start of new versions behind it.
edge = {
  # Which locations of CloudFront are used. PriceClass_All: all of them. PriceClass_200 and
  # PriceClass_100 are cheaper, but slower for customers in Australia and New Zealand.
  price_class = "PriceClass_All"
  # One more common cache in front of our servers: fewer requests reach them, small extra cost.
  origin_shield = true
  # A new version of the website and the mobile API first receives this share of the visitors,
  # for this number of minutes. Alarms in this time bring the old version back.
  canary_percent = 10
  bake_minutes   = 15
}

network = {
  nat_gateway_per_zone  = true
  endpoint_zones        = 3
  all_private_endpoints = true
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = true
}

# Which parts of the network each group reaches through the VPN.
vpn = {
  zones = 2
  group_tiers = {
    operations   = ["app", "data", "analytics", "access", "endpoints"]
    developers   = ["access"]
    data-science = ["analytics", "access", "endpoints"]
    support-l2   = ["access"]
    emergency    = ["app", "data", "analytics", "access", "endpoints"]
  }
}
