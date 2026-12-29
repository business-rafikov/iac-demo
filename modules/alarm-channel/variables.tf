variable "name" {
  description = "Prefix of all names."
  type        = string
}
variable "channel" {
  description = "telegram or on-call."
  type        = string
  validation {
    condition     = contains(["telegram", "on-call"], var.channel)
    error_message = "Unknown channel."
  }
}
variable "label" {
  description = "Environment as the first word of every message, for example DEVELOPMENT."
  type        = string
}
variable "topics" {
  description = "Alarm topics to forward. A topic with a label of its own uses it instead of var.label."
  type        = map(object({ arn = string, region = string, level = string, label = optional(string) }))
}
variable "chat_id" {
  description = "Telegram group. Not used by on-call."
  type        = string
  default     = ""
}
variable "service_url" {
  description = "Address for events of the on-call service. Not used by telegram."
  type        = string
  default     = ""
}
variable "repository_url" {
  description = "Repository with the runbooks, for links in messages."
  type        = string
}
variable "failure_topic_arn" {
  description = "Topic that reports a failure of this channel by e-mail."
  type        = string
}
variable "secrets_kms_key_arn" {
  description = "Key for the secret."
  type        = string
}
variable "logs_kms_key_arn" {
  description = "Key for the log group."
  type        = string
}
variable "log_retention_days" {
  description = "Retention of logs."
  type        = number
}
