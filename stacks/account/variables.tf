variable "regions" {
  description = "All regions that the account uses."
  type        = list(string)
}
variable "github_repository_subject" {
  description = "Beginning of the subject in tokens of this repository, with the unchangeable numbers of owner and repository."
  type        = string
  validation {
    condition     = can(regex("^repo:[^*@]+@[0-9]+/[^*@]+@[0-9]+$", var.github_repository_subject))
    error_message = "Expected repo:<owner>@<owner number>/<repository>@<repository number> without wildcards."
  }
}
variable "monthly_budget_usd" {
  description = "Monthly limit of the account."
  type        = number
}
variable "cost_alerts" {
  description = "When cost alarms are raised. Percent of monthly_budget_usd; adaptive compares with the average of past costs and needs at least one full month of them."
  type = object({
    month_percent    = optional(list(number), [50, 80, 100])
    forecast_percent = optional(list(number), [100])
    day_percent      = optional(number, 150)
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
variable "service_budgets_usd" {
  description = "Monthly limits of single services, by their billing name."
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
variable "cost_receivers" {
  description = "At least two receivers of cost alarms: e-mail or https address."
  type        = list(string)
  validation {
    condition     = length(var.cost_receivers) >= 2
    error_message = "Cost alarms must reach at least two receivers."
  }
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
