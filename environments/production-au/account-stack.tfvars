regions            = ["ap-southeast-2", "ap-southeast-4", "us-east-1"]
monthly_budget_usd = 5000
stop_at_budget     = false
# Percent of the limit; alarms only, nothing is stopped. After the first full month of costs
# add: adaptive = {}   Then alarms also follow the average of past costs: claude/costs.md.
cost_alerts = {
  month_percent    = [50, 80, 100, 125, 150]
  forecast_percent = [100, 150]
  day_percent      = 150
}
cost_receivers = ["operations@example.com", "finance@example.com"]
has_workload   = true
service_budgets_usd = {
  "Amazon Bedrock"    = 1000
  "Amazon CloudFront" = 1000
}
