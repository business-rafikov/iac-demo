variable "name" {
  description = "Name of the cache, at most 40 characters."
  type        = string
}
variable "vpc_id" {
  description = "Network."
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
variable "node_type" {
  description = "Size of a node."
  type        = string
}
variable "nodes" {
  description = "Primary plus replicas. Two or more give automatic failover."
  type        = number
}
variable "snapshot_days" {
  description = "Days to keep snapshots."
  type        = number
}
variable "maintenance_window" {
  description = "Weekly window, UTC."
  type        = string
}
variable "token_version" {
  description = "Increase by one to replace the access token."
  type        = number
  default     = 1
}
variable "secret_prefix" {
  description = "Prefix of secret names."
  type        = string
}
variable "kms_key_arn" {
  description = "Key for data."
  type        = string
}
variable "secrets_kms_key_arn" {
  description = "Key for secrets."
  type        = string
}
