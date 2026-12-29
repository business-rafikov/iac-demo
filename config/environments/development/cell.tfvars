cell          = "development"
short_name    = "dev"
second_region = "ap-southeast-1"

# Quiet hours of this region, UTC.
maintenance = {
  backup_window      = "20:00-21:00"
  maintenance_window = "sun:21:30-sun:22:30"
  backup_hour        = 19
}

# Check whether Managed Grafana is offered in this region before switching it on.
grafana_enabled = false

# Outside these hours services and databases stop.
office_hours = {
  start    = "cron(30 7 ? * MON-FRI *)"
  stop     = "cron(30 21 ? * MON-FRI *)"
  timezone = "Asia/Kolkata"
}
