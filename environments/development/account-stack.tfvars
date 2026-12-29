regions            = ["ap-south-1", "us-east-1"]
monthly_budget_usd = 1000
stop_at_budget     = true
cost_receivers     = ["operations@example.com", "finance@example.com"]
has_workload       = true
service_budgets_usd = {
  "Amazon Bedrock"    = 100
  "Amazon CloudFront" = 100
}
