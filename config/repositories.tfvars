# GitHub repositories that may store images. This repository itself is in common.tfvars.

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
