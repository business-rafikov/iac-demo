variable "accounts" {
  description = "Member accounts. email only if it differs from contacts.aws_accounts; unit is foundation, development or production."
  type = map(object({
    email = optional(string)
    unit  = string
  }))
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
