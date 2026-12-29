variable "name" {
  description = "Globally unique name of the bucket."
  type        = string
}

variable "kms_key_arn" {
  description = "Customer managed key. Null means SSE-S3, needed for log deliveries that do not support KMS."
  type        = string
  default     = null
}

variable "object_lock_days" {
  description = "Days during which nobody can delete an object. 0 switches the lock off."
  type        = number
  default     = 0
}

variable "expiration_days" {
  description = "Delete objects after this number of days. 0 keeps them."
  type        = number
  default     = 0
}

variable "noncurrent_days" {
  description = "Keep replaced or deleted versions for this number of days."
  type        = number
  default     = 30
}

variable "intelligent_tiering" {
  description = "Let S3 move rarely read objects to cheaper storage."
  type        = bool
  default     = false
}

variable "policy_documents" {
  description = "Additional bucket policy documents in JSON."
  type        = list(string)
  default     = []
}

variable "backup_tag" {
  description = "Value of the tag Backup: daily or none."
  type        = string
  default     = "none"
}
