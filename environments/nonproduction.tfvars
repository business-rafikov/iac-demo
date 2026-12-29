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

edge = {
  price_class    = "PriceClass_All"
  origin_shield  = false
  canary_percent = 10
  bake_minutes   = 2
}
