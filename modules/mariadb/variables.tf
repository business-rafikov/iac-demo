variable "name" {
  description = "Name of the server."
  type        = string
}
variable "vpc_id" {
  description = "Network of the server."
  type        = string
}
variable "subnet_ids" {
  description = "Subnets of the data tier."
  type        = list(string)
}
variable "client_security_group_ids" {
  description = "Who may connect: name to security group."
  type        = map(string)
}
variable "engine_version" {
  description = "MariaDB version. Major and minor part only, so that corrections are installed automatically."
  type        = string
  default     = "11.8"
}
variable "database_name" {
  description = "First schema on the server."
  type        = string
}
variable "instance_class" {
  description = "Size of the server."
  type        = string
}
variable "storage_gb" {
  description = "Initial storage."
  type        = number
}
variable "max_storage_gb" {
  description = "Upper limit of automatic growth."
  type        = number
}
variable "multi_az" {
  description = "Standby in a second zone with automatic failover."
  type        = bool
}
variable "replica_count" {
  description = "Read replicas."
  type        = number
  default     = 0
}
variable "parameters" {
  description = "Additional server parameters."
  type        = map(string)
  default     = {}
}
variable "users" {
  description = "Application users: schema they work with, statements that grant their rights, and whether they read from the replica."
  type = map(object({
    schema      = string
    grants      = list(string)
    use_replica = optional(bool, false)
  }))
}
variable "secret_prefix" {
  description = "Prefix of secret names."
  type        = string
}
variable "password_version" {
  description = "Version of the initial passwords."
  type        = number
  default     = 1
}
variable "rotation_lambda_arn" {
  description = "Function that rotates passwords of users. Null until the users exist in the database."
  type        = string
  default     = null
}
variable "backup_retention_days" {
  description = "Days of point-in-time recovery."
  type        = number
}
variable "backup_window" {
  description = "Daily window for snapshots, UTC."
  type        = string
}
variable "maintenance_window" {
  description = "Weekly window for maintenance, UTC."
  type        = string
}
variable "deletion_protection" {
  description = "Refuse deletion and keep a final snapshot."
  type        = bool
}
variable "kms_key_arn" {
  description = "Key for data."
  type        = string
}
variable "secrets_kms_key_arn" {
  description = "Key for secrets."
  type        = string
}
variable "logs_kms_key_arn" {
  description = "Key for log groups."
  type        = string
}
variable "log_retention_days" {
  description = "Retention of server logs."
  type        = number
}
