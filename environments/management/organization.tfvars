accounts = {
  security      = { email = "aws+security@example.com", unit = "foundation", regions = [] }
  log-archive   = { email = "aws+log-archive@example.com", unit = "foundation", regions = [] }
  backup        = { email = "aws+backup@example.com", unit = "foundation", regions = [] }
  shared        = { email = "aws+shared@example.com", unit = "foundation", regions = [] }
  development   = { email = "aws+development@example.com", unit = "development", regions = ["ap-south-1", "us-east-1"] }
  testing       = { email = "aws+testing@example.com", unit = "development", regions = ["eu-west-1", "us-east-1"] }
  production-eu = { email = "aws+production-eu@example.com", unit = "production", regions = ["eu-west-1", "eu-central-1", "us-east-1"] }
  production-us = { email = "aws+production-us@example.com", unit = "production", regions = ["us-east-1", "us-west-2"] }
  production-au = { email = "aws+production-au@example.com", unit = "production", regions = ["ap-southeast-2", "ap-southeast-4", "us-east-1"] }
}
security_regions = ["eu-west-1", "eu-central-1", "us-east-1", "us-west-2", "ap-southeast-2", "ap-southeast-4", "ap-south-1"]
