# Sizes of development and testing: the same parts as production, small and stopped at night.
public_access            = false
protected                = false
log_retention_days       = 14
database_max_connections = 100

services = {
  wordpress-web      = { cpu = 512, memory = 1024, min = 1, max = 2 }
  wordpress-admin    = { cpu = 256, memory = 512, min = 1, max = 1 }
  wordpress-webhooks = { cpu = 256, memory = 512, min = 1, max = 2 }
  crm-web            = { cpu = 256, memory = 512, min = 1, max = 2 }
  crm-api            = { cpu = 256, memory = 512, min = 1, max = 2 }
  crm-webhooks       = { cpu = 256, memory = 512, min = 1, max = 2 }
  crm-worker         = { cpu = 256, memory = 512, min = 1, max = 2 }
  crm-scheduler      = { cpu = 256, memory = 512, min = 1, max = 1 }
  crm-jobs           = { cpu = 256, memory = 512, min = 1, max = 3 }
  crm-locations      = { cpu = 256, memory = 512, min = 1, max = 1 }
  mobile-api         = { cpu = 256, memory = 512, min = 1, max = 2 }
  rag-agent          = { cpu = 256, memory = 512, min = 1, max = 2 }
  evaluation         = { cpu = 256, memory = 512, min = 1, max = 1 }
  logging            = { cpu = 256, memory = 512, min = 1, max = 2 }
  otel-collector     = { cpu = 256, memory = 512, min = 1, max = 1 }
}

databases = {
  crm        = { instance_class = "db.t4g.medium", storage_gb = 30, max_storage_gb = 100, multi_az = false, replica_count = 0 }
  wordpress  = { instance_class = "db.t4g.small", storage_gb = 20, max_storage_gb = 50, multi_az = false, replica_count = 0 }
  evaluation = { instance_class = "db.t4g.small", storage_gb = 20, max_storage_gb = 50, multi_az = false, replica_count = 0 }
  reports    = { instance_class = "db.t4g.small", storage_gb = 20, max_storage_gb = 50, multi_az = false, replica_count = 0 }
}

cache = { node_type = "cache.t4g.micro", nodes = 1 }

kafka = { instance_type = "kafka.t3.small", storage_gb = 20, max_storage_gb = 50, retention_hours = 24 }

clickhouse = {
  data_nodes           = 1
  data_instance_type   = "t4g.medium"
  keeper_instance_type = "t4g.small"
  data_storage_gb      = 50
  data_retention_days  = 14
}

# The entry for customers: CloudFront, the worldwide network of AWS that keeps copies of pages
# and pictures close to visitors, and the careful start of new versions behind it.
edge = {
  # Which locations of CloudFront are used. PriceClass_All: all of them. PriceClass_200 and
  # PriceClass_100 are cheaper, but slower for customers in Australia and New Zealand.
  price_class = "PriceClass_All"
  # One more common cache in front of our servers: fewer requests reach them, small extra cost.
  origin_shield = false
  # A new version of the website and the mobile API first receives this share of the visitors,
  # for this number of minutes. Alarms in this time bring the old version back.
  canary_percent = 10
  bake_minutes   = 2
}

network = {
  nat_gateway_per_zone  = false
  endpoint_zones        = 1
  all_private_endpoints = false
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = false
}

# Which parts of the network each group reaches through the VPN.
vpn = {
  zones = 1
  group_tiers = {
    operations   = ["app", "data", "analytics", "access", "endpoints"]
    developers   = ["edge", "access", "analytics", "data", "endpoints"]
    data-science = ["analytics", "access", "endpoints"]
    support-l2   = ["access"]
    emergency    = ["app", "data", "analytics", "access", "endpoints"]
  }
}
