cell          = "testing"
short_name    = "tst"
second_region = "eu-central-1"

network = {
  cidr                  = "10.50.0.0/16"
  nat_gateway_per_zone  = false
  endpoint_zones        = 1
  all_private_endpoints = false
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = false
}

vpn = {
  client_cidr        = "10.150.0.0/20"
  zones              = 1
  saml_metadata_file = "../../environments/testing/vpn-saml-metadata.xml"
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
