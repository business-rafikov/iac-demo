accounts = {
  security      = { unit = "foundation", regions = [] }
  log-archive   = { unit = "foundation", regions = [] }
  backup        = { unit = "foundation", regions = [] }
  shared        = { unit = "foundation", regions = [] }
  development   = { unit = "development", regions = ["ap-south-1", "us-east-1"] }
  testing       = { unit = "development", regions = ["eu-west-1", "us-east-1"] }
  production-eu = { unit = "production", regions = ["eu-west-1", "eu-central-1", "us-east-1"] }
  production-us = { unit = "production", regions = ["us-east-1", "us-west-2"] }
  production-au = { unit = "production", regions = ["ap-southeast-2", "ap-southeast-4", "us-east-1"] }
}
security_regions = ["eu-west-1", "eu-central-1", "us-east-1", "us-west-2", "ap-southeast-2", "ap-southeast-4", "ap-south-1"]
