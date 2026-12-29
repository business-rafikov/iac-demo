# All budgets and cost alarms, in units: the value of a unit is in money.tfvars. claude/costs.md.
budgets = {
  # Limit of each AWS account for a month.
  monthly = {
    management    = 100
    security      = 200
    log-archive   = 100
    backup        = 300
    shared        = 200
    development   = 1000
    testing       = 1000
    production-eu = 5000
    production-us = 5000
    production-au = 5000
  }

  # Own limits of expensive services in each account with an environment.
  services = {
    production = { "Amazon Bedrock" = 1000, "Amazon CloudFront" = 1000 }
    other      = { "Amazon Bedrock" = 100, "Amazon CloudFront" = 100 }
  }

  # Percent of the limit at which alarms are raised. After the first full month of costs
  # add: adaptive = {}   Then alarms also follow the average of past costs.
  alerts = {
    production = { month_percent = [50, 80, 100, 125, 150], forecast_percent = [100, 150], day_percent = 150 }
    other      = { month_percent = [50, 80, 100], forecast_percent = [100], day_percent = 150 }
  }

  # Accounts in which nothing new can be created at 100 %. Never production.
  stop_at_limit = ["development", "testing"]
}
