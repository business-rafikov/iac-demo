# The same file in every stack; checked by scripts/check_common.py.
variable "common" {
  description = "Values shared by all accounts: config/common.tfvars."
  type = object({
    project = string
    domain  = string
    owner   = string
    github = object({
      owner         = string
      owner_id      = string
      repository    = string
      repository_id = string
    })
    organization_id = string
    account_ids     = map(string)
    regions         = map(list(string))
    identity_groups = map(string)
  })
  validation {
    condition = alltrue([
      can(regex("^[A-Za-z0-9-]+$", var.common.github.owner)),
      can(regex("^[A-Za-z0-9._-]+$", var.common.github.repository)),
      can(regex("^[0-9]+$", var.common.github.owner_id)),
      can(regex("^[0-9]+$", var.common.github.repository_id)),
    ])
    error_message = "common.github needs exact names and numbers without wildcards."
  }
}

variable "contacts" {
  description = "All addresses and who receives which alarms: config/contacts.tfvars."
  type = object({
    addresses = map(string)
    alarms = object({
      critical = list(string)
      warning  = list(string)
      business = list(string)
      cost     = list(string)
      security = list(string)
    })
    aws_accounts = string
    telegram     = optional(object({ chats = object({ production = string, other = string }) }))
    on_call      = optional(object({ url = string }))
  })
  validation {
    condition     = alltrue([for role in flatten(values(var.contacts.alarms)) : contains(keys(var.contacts.addresses), role)])
    error_message = "contacts.alarms names a role that is missing in contacts.addresses."
  }
  validation {
    condition     = alltrue([for roles in values(var.contacts.alarms) : length(roles) > 0])
    error_message = "Every kind of alarm needs a receiver."
  }
  validation {
    condition     = length(distinct([for role in var.contacts.alarms.cost : lookup(var.contacts.addresses, role, role)])) >= 2
    error_message = "Cost alarms must reach at least two receivers."
  }
  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+$", var.contacts.addresses["security"]))
    error_message = "The role security needs an e-mail address."
  }
  validation {
    condition     = length(split("%s", var.contacts.aws_accounts)) == 2
    error_message = "contacts.aws_accounts must contain %s once."
  }
  validation {
    condition     = var.contacts.telegram == null || alltrue([for chat in values(try(var.contacts.telegram.chats, {})) : can(regex("^-[0-9]+$", chat))])
    error_message = "The number of a Telegram group is negative, for example -1001234567890."
  }
  validation {
    condition     = var.contacts.on_call == null || can(regex("^https://", try(var.contacts.on_call.url, "")))
    error_message = "contacts.on_call.url must begin with https://."
  }
}

variable "environment" {
  description = "management, shared, development, testing or production."
  type        = string
  validation {
    condition     = contains(["management", "shared", "development", "testing", "production"], var.environment)
    error_message = "Unknown environment."
  }
}

variable "account" {
  description = "Key of the account in common.account_ids."
  type        = string
}

variable "region" {
  description = "Main region of the stack."
  type        = string
  validation {
    condition     = var.region == try(var.common.regions[var.account][0], "")
    error_message = "The main region has to be the first one of this account in common.regions."
  }
}

locals {
  # Addresses by kind of alarm.
  receivers = {
    for alarm, roles in var.contacts.alarms : alarm => distinct([for role in roles : var.contacts.addresses[role]])
  }

  default_tags = {
    Project     = var.common.project
    Environment = var.environment
    Account     = var.account
    Owner       = var.common.owner
    ManagedBy   = "terraform"
    Repository  = "${var.common.github.owner}/${var.common.github.repository}"
  }
}
