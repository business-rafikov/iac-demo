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

edge = {
  price_class    = "PriceClass_All"
  origin_shield  = true
  canary_percent = 10
  bake_minutes   = 15
}
