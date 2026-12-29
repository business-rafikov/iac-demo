# Private addresses of each environment. The ranges must not overlap each other or the networks
# of offices and partners. After the first deployment a change means building everything anew.
networks = {
  production-eu = { servers = "10.10.0.0/16", vpn_clients = "10.110.0.0/20" }
  production-us = { servers = "10.20.0.0/16", vpn_clients = "10.120.0.0/20" }
  production-au = { servers = "10.30.0.0/16", vpn_clients = "10.130.0.0/20" }
  development   = { servers = "10.40.0.0/16", vpn_clients = "10.140.0.0/20" }
  testing       = { servers = "10.50.0.0/16", vpn_clients = "10.150.0.0/20" }
}
