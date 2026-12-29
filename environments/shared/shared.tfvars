organization_id = "o-exampleorgid"

# Take the numbers from: gh api repos/<owner>/<repository> --jq '.owner.id, .id'
pushers = {
  infrastructure = {
    subject = "repo:business-rafikov@372732489/iac-demo@1516597715"
    images  = ["toolbox", "clickhouse", "otel-collector"]
  }
  wordpress  = { subject = "repo:business-rafikov@372732489/wordpress@1", images = ["wordpress"] }
  crm        = { subject = "repo:business-rafikov@372732489/crm@2", images = ["crm"] }
  mobile-api = { subject = "repo:business-rafikov@372732489/mobile-api@3", images = ["mobile-api"] }
  rag-agent  = { subject = "repo:business-rafikov@372732489/rag-agent@4", images = ["rag-agent"] }
  evaluation = { subject = "repo:business-rafikov@372732489/evaluation@5", images = ["evaluation"] }
  logging    = { subject = "repo:business-rafikov@372732489/logging@6", images = ["logging"] }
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
