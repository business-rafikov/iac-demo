cell_regions = ["eu-west-1", "us-east-1", "ap-southeast-2", "ap-south-1"]

cells = {
  eu          = { account = "production-eu", countries = ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE", "GB", "NO", "IS", "LI", "CH"] }
  us          = { account = "production-us", countries = ["US", "CA"] }
  au          = { account = "production-au", countries = ["AU", "NZ"] }
  development = { account = "development", countries = [] }
  testing     = { account = "testing", countries = [] }
}
default_cell  = "eu"
catalog_owner = "eu"
