variable "name" {
  description = "Prefix of all names."
  type        = string
}
variable "second_region" {
  description = "Region for the copy, in the same legal area as the cell."
  type        = string
}
variable "backup_account_vault_arn" {
  description = "Locked vault in the backup account, same region as the cell."
  type        = string
}
variable "hour_utc" {
  description = "Hour of the daily backup, the quietest one of the cell."
  type        = number
  validation {
    condition     = var.hour_utc >= 0 && var.hour_utc <= 19
    error_message = "Choose an hour between 0 and 19; later steps follow up to 4 hours after it."
  }
}
variable "database_arns" {
  description = "Databases whose restoring is tried."
  type        = list(string)
}
variable "database_subnet_group" {
  description = "Subnets for restored test databases."
  type        = string
}
variable "kms_key_arn" {
  description = "Key for backups; the backup account may read with it."
  type        = string
}
variable "alarm_topic_arn" {
  description = "Topic for alarms."
  type        = string
}
