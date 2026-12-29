variable "accounts" {
  description = "Member accounts. email only if it differs from contacts.aws_accounts; unit is foundation, development or production."
  type = map(object({
    email = optional(string)
    unit  = string
  }))
}
variable "emulation_accounts" {
  description = "Accounts in which critical situations may be caused on purpose: config/emulators.tfvars."
  type        = list(string)
  validation {
    condition     = alltrue([for name in var.emulation_accounts : try(var.accounts[name].unit, "foundation") != "foundation"])
    error_message = "Only accounts with an environment."
  }
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
