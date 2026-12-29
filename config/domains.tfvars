# Foreign names that our servers may call. This is the only place. Production blocks all
# other names, development and testing only record them: claude/network-and-vpn.md.
# Names of AWS and our own internal names are always permitted and do not belong here.
# "*.example.org" permits all names below example.org, but not example.org itself.
allowed_domains = {
  # All environments, by purpose.
  everywhere = {
    push-messages = ["fcm.googleapis.com", "oauth2.googleapis.com", "api.push.apple.com"]
    # Setup and updates of the ClickHouse servers; without them a new server does not start.
    server-updates = ["*.ubuntu.com", "api.snapcraft.io", "*.snapcraftcontent.com"]
    # payment-gateways = []
  }

  # Additional names of single environments, for example banks of one market.
  only = {
    production-eu = {}
    production-us = {}
    production-au = {}
    development   = {}
    testing       = {}
  }
}
