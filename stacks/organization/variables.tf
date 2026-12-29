variable "accounts" {
  description = "Member accounts. email only if it differs from contacts.aws_accounts; unit is foundation, development or production."
  type = map(object({
    email = optional(string)
    unit  = string
  }))
}
variable "chaos_accounts" {
  description = "Accounts in which chaos experiments are permitted: config/chaos.tfvars."
  type        = list(string)
  validation {
    condition     = alltrue([for name in var.chaos_accounts : try(var.accounts[name].unit, "foundation") != "foundation"])
    error_message = "Only accounts with an environment."
  }
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
