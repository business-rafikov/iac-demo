cell          = "eu"
short_name    = "eu"
second_region = "eu-central-1"

network = {
  cidr                  = "10.10.0.0/16"
  nat_gateway_per_zone  = true
  endpoint_zones        = 3
  all_private_endpoints = true
  # First only record unknown names, then block them: claude/network-and-vpn.md.
  block_unlisted_domains = true
}

vpn = {
  client_cidr        = "10.110.0.0/20"
  zones              = 2
  saml_metadata_file = "../../environments/production-eu/vpn-saml-metadata.xml"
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
  backup_window      = "01:00-02:00"
  maintenance_window = "sun:02:30-sun:03:30"
  backup_hour        = 2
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
