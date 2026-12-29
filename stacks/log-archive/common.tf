# The same file in every stack; checked by scripts/check_common.py.
variable "common" {
  description = "Values shared by all accounts: environments/common.tfvars."
  type = object({
    project         = string
    domain          = string
    owner           = string
    github_owner    = string
    account_ids     = map(string)
    identity_groups = map(string)
  })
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
}

locals {
  default_tags = {
    Project     = var.common.project
    Environment = var.environment
    Account     = var.account
    Owner       = var.common.owner
    ManagedBy   = "terraform"
    Repository  = "${var.common.github_owner}/iac-demo"
  }
}
