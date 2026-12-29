variable "name" {
  description = "Alias of the key without the prefix alias/."
  type        = string
}

variable "description" {
  description = "What the key protects."
  type        = string
}

variable "service_principals" {
  description = "AWS services that use the key directly, for example sns.amazonaws.com."
  type        = list(string)
  default     = []
}

variable "allow_cloudwatch_logs" {
  description = "Permit encryption of CloudWatch log groups of this account and region."
  type        = bool
  default     = false
}

variable "cloudfront_distribution_arns" {
  description = "ARN patterns of the distributions that read encrypted objects."
  type        = list(string)
  default     = []
}

variable "reader_account_ids" {
  description = "Accounts that copy encrypted backups."
  type        = list(string)
  default     = []
}
