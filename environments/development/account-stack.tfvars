regions            = ["ap-south-1", "us-east-1"]
monthly_budget_usd = 1000
stop_at_budget     = true
cost_receivers     = ["operations@example.com", "finance@example.com"]
# Numbers of owner and repository: gh api repos/<owner>/<repository> --jq '.owner.id, .id'
github_repository_subject = "repo:business-rafikov@372732489/iac-demo@1516597715"
has_workload              = true
service_budgets_usd = {
  "Amazon Bedrock"    = 100
  "Amazon CloudFront" = 100
}
