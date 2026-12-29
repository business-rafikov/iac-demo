organization_id = "o-exampleorgid"

# Images built by this repository itself.
infrastructure_images = ["toolbox", "clickhouse", "otel-collector"]

# Application repositories of the same GitHub owner and the images that each may push.
# Number: gh api repos/<owner>/<repository> --jq .id
pushers = {
  wordpress  = { repository = "wordpress", repository_id = "0", images = ["wordpress"] }
  crm        = { repository = "crm", repository_id = "0", images = ["crm"] }
  mobile-api = { repository = "mobile-api", repository_id = "0", images = ["mobile-api"] }
  rag-agent  = { repository = "rag-agent", repository_id = "0", images = ["rag-agent"] }
  evaluation = { repository = "evaluation", repository_id = "0", images = ["evaluation"] }
  logging    = { repository = "logging", repository_id = "0", images = ["logging"] }
}

cell_regions = ["eu-west-1", "us-east-1", "ap-southeast-2", "ap-south-1"]

cells = {
  eu          = { account = "production-eu", countries = ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE", "GB", "NO", "IS", "LI", "CH"] }
  us          = { account = "production-us", countries = ["US", "CA"] }
  au          = { account = "production-au", countries = ["AU", "NZ"] }
  development = { account = "development", countries = [] }
  testing     = { account = "testing", countries = [] }
}
default_cell     = "eu"
catalog_owner    = "eu"
security_contact = "security@example.com"
