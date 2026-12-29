variable "regions" {
  description = "All regions that the account uses."
  type        = list(string)
}
variable "money" {
  description = "Value of the unit in which all budgets are written: environments/money.tfvars."
  type = object({
    unit = object({ amount = number, currency = string })
    aws  = object({ currency = string, rate = number })
  })
  validation {
    condition     = var.money.unit.amount > 0 && var.money.aws.rate > 0
    error_message = "The value of a unit and the rate must be greater than 0."
  }
  validation {
    condition     = alltrue([for code in [var.money.unit.currency, var.money.aws.currency] : can(regex("^[A-Z]{3}$", code))])
    error_message = "A currency is a code of three capital letters, for example EUR."
  }
  validation {
    condition     = (var.money.unit.currency == var.money.aws.currency) == (var.money.aws.rate == 1)
    error_message = "The rate is 1 for the same currency and must be entered for different ones."
  }
}
variable "monthly_budget" {
  description = "Monthly limit of the account in units."
  type        = number
}
variable "cost_alerts" {
  description = "When cost alarms are raised. Percent of monthly_budget; unusual_minimum in units; adaptive compares with the average of past costs and needs at least one full month of them."
  type = object({
    month_percent    = optional(list(number), [50, 80, 100])
    forecast_percent = optional(list(number), [100])
    day_percent      = optional(number, 150)
    unusual_minimum  = optional(number, 20)
    adaptive = optional(object({
      months        = optional(number, 3)
      days          = optional(number, 14)
      month_percent = optional(number, 130)
    }))
  })
  default = {}
  validation {
    condition     = contains(var.cost_alerts.month_percent, 100)
    error_message = "Reaching the monthly limit itself must always raise an alarm."
  }
  validation {
    condition     = length(var.cost_alerts.month_percent) + length(var.cost_alerts.forecast_percent) <= 10
    error_message = "AWS permits at most 10 alarms per budget."
  }
  validation {
    condition = var.cost_alerts.adaptive == null ? true : (
      var.cost_alerts.adaptive.months >= 1 && var.cost_alerts.adaptive.months <= 12 &&
      var.cost_alerts.adaptive.days >= 1 && var.cost_alerts.adaptive.days <= 60 &&
      var.cost_alerts.adaptive.month_percent > 100
    )
    error_message = "Permitted: 1-12 months, 1-60 days, more than 100 percent."
  }
}
variable "service_budgets" {
  description = "Monthly limits of single services in units, by their billing name."
  type        = map(number)
  default     = {}
}
variable "stop_at_budget" {
  description = "Forbid new resources when the limit is reached. Never in production."
  type        = bool
  validation {
    condition     = !(var.stop_at_budget && var.environment == "production")
    error_message = "Production is never stopped automatically."
  }
}
variable "has_workload" {
  description = "The account runs services, so quotas are watched."
  type        = bool
  default     = false
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
