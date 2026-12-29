regions            = ["ap-southeast-2", "ap-southeast-4", "us-east-1"]
monthly_budget_usd = 5000
stop_at_budget     = false
cost_receivers     = ["operations@example.com", "finance@example.com"]
# Numbers of owner and repository: gh api repos/<owner>/<repository> --jq '.owner.id, .id'
github_repository_subject = "repo:business-rafikov@372732489/iac-demo@1516597715"
has_workload              = true
service_budgets_usd = {
  "Amazon Bedrock"    = 1000
  "Amazon CloudFront" = 1000
}
