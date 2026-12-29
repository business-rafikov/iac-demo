# Budgets are in units; their value is in environments/money.tfvars.
regions        = ["ap-southeast-2", "ap-southeast-4", "us-east-1"]
monthly_budget = 5000
stop_at_budget = false
# Percent of the limit; alarms only, nothing is stopped. After the first full month of costs
# add: adaptive = {}   Then alarms also follow the average of past costs: claude/costs.md.
cost_alerts = {
  month_percent    = [50, 80, 100, 125, 150]
  forecast_percent = [100, 150]
  day_percent      = 150
}
has_workload = true
service_budgets = {
  "Amazon Bedrock"    = 1000
  "Amazon CloudFront" = 1000
}
