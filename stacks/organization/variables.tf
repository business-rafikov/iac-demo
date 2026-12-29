variable "accounts" {
  description = "Member accounts. email only if it differs from contacts.aws_accounts; unit is foundation, development or production; regions limits the account."
  type = map(object({
    email   = optional(string)
    unit    = string
    regions = list(string)
  }))
}
variable "security_regions" {
  description = "Regions with detection of attacks."
  type        = list(string)
}
variable "archive_ready" {
  description = "The stack log-archive exists. False only in the first run (README.md, Setup)."
  type        = bool
  default     = true
}
