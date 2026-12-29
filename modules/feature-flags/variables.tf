variable "name" {
  description = "Prefix of all names."
  type        = string
}
variable "environment" {
  description = "Name of the cell."
  type        = string
}
variable "flags" {
  description = "Features: who sees them, who owns them, and when the flag is removed."
  type = map(object({
    description = string
    owner       = string
    remove_by   = string
    enabled     = bool
    countries   = list(string)
    percent     = number
  }))
  validation {
    condition     = alltrue([for flag in values(var.flags) : flag.percent >= 0 && flag.percent <= 100 && can(formatdate("YYYY", "${flag.remove_by}T00:00:00Z"))])
    error_message = "percent must be between 0 and 100, and remove_by a date such as 2027-06-30."
  }
}
variable "rollout_minutes" {
  description = "Time over which a change reaches all containers."
  type        = number
}
variable "rollback_alarm_arns" {
  description = "Alarms that take a change of flags back."
  type        = list(string)
  validation {
    condition     = length(var.rollback_alarm_arns) > 0 && length(var.rollback_alarm_arns) <= 5
    error_message = "One to five alarms: without one, faulty flags stay."
  }
}
