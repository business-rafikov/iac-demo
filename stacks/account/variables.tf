variable "money" {
  description = "Value of the unit in which all budgets are written: config/money.tfvars."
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
variable "budgets" {
  description = "Budgets of all accounts in units: config/budgets.tfvars. alerts are percent, unusual_minimum is in units; adaptive compares with the average of past costs and needs at least one full month of them."
  type = object({
    monthly  = map(number)
    services = object({ production = map(number), other = map(number) })
    alerts = map(object({
      month_percent    = optional(list(number), [50, 80, 100])
      forecast_percent = optional(list(number), [100])
      day_percent      = optional(number, 150)
      unusual_minimum  = optional(number, 20)
      adaptive = optional(object({
        months        = optional(number, 3)
        days          = optional(number, 14)
        month_percent = optional(number, 130)
      }))
    }))
    stop_at_limit = list(string)
  })
  validation {
    condition     = toset(keys(var.budgets.monthly)) == toset(keys(var.common.account_ids)) && alltrue([for units in values(var.budgets.monthly) : units > 0])
    error_message = "Every account needs a monthly budget greater than 0, and no unknown account may have one."
  }
  validation {
    condition     = toset(keys(var.budgets.alerts)) == toset(["production", "other"])
    error_message = "budgets.alerts needs production and other."
  }
  validation {
    condition     = alltrue([for alerts in values(var.budgets.alerts) : contains(alerts.month_percent, 100)])
    error_message = "Reaching the monthly limit itself must always raise an alarm."
  }
  validation {
    condition     = alltrue([for alerts in values(var.budgets.alerts) : length(alerts.month_percent) + length(alerts.forecast_percent) <= 10])
    error_message = "AWS permits at most 10 alarms per budget."
  }
  validation {
    condition = alltrue([for alerts in values(var.budgets.alerts) : alerts.adaptive == null ? true : (
      alerts.adaptive.months >= 1 && alerts.adaptive.months <= 12 &&
      alerts.adaptive.days >= 1 && alerts.adaptive.days <= 60 &&
      alerts.adaptive.month_percent > 100
    )])
    error_message = "Permitted: 1-12 months, 1-60 days, more than 100 percent."
  }
  validation {
    condition     = length(setsubtract(var.budgets.stop_at_limit, ["development", "testing"])) == 0
    error_message = "Only development and testing may be stopped automatically."
  }
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
