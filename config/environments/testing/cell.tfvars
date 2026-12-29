cell          = "testing"
short_name    = "tst"
second_region = "eu-central-1"

# Quiet hours of this region, UTC.
maintenance = {
  backup_window      = "01:00-02:00"
  maintenance_window = "sun:02:30-sun:03:30"
  backup_hour        = 2
}

# Outside these hours services and databases stop.
office_hours = {
  start    = "cron(0 6 ? * MON-FRI *)"
  stop     = "cron(0 20 ? * MON-FRI *)"
  timezone = "Asia/Dubai"
}
