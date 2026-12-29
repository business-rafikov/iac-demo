cell          = "au"
short_name    = "au"
second_region = "ap-southeast-4"

# Quiet hours of this region, UTC.
maintenance = {
  backup_window      = "15:00-16:00"
  maintenance_window = "sun:16:30-sun:17:30"
  backup_hour        = 16
}

# Smaller market: no read replica (RAG reads from the primary) and less space for logs.
databases = {
  crm        = { instance_class = "db.r7g.large", storage_gb = 200, max_storage_gb = 1000, multi_az = true, replica_count = 0 }
  wordpress  = { instance_class = "db.m7g.large", storage_gb = 100, max_storage_gb = 400, multi_az = true, replica_count = 0 }
  evaluation = { instance_class = "db.t4g.medium", storage_gb = 50, max_storage_gb = 200, multi_az = true, replica_count = 0 }
  reports    = { instance_class = "db.t4g.medium", storage_gb = 50, max_storage_gb = 200, multi_az = true, replica_count = 0 }
}

clickhouse = {
  data_nodes           = 2
  data_instance_type   = "r7g.large"
  keeper_instance_type = "t4g.small"
  data_storage_gb      = 250
  data_retention_days  = 90
}
