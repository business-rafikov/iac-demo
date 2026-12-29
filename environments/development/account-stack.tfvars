# Budgets are in units; their value is in environments/money.tfvars.
regions        = ["ap-south-1", "us-east-1"]
monthly_budget = 1000
stop_at_budget = true
has_workload   = true
service_budgets = {
  "Amazon Bedrock"    = 100
  "Amazon CloudFront" = 100
}
