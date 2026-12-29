variable "name" {
  description = "Prefix of all names, at most 20 characters."
  type        = string
}
variable "vpc_id" {
  description = "Network."
  type        = string
}
variable "vpc_cidr" {
  description = "Address range of the network."
  type        = string
}
variable "subnet_ids" {
  description = "Three subnets of the analytics tier."
  type        = list(string)
}
variable "client_security_group_ids" {
  description = "Who may connect: name to security group."
  type        = map(string)
}
variable "private_zone_id" {
  description = "Private DNS zone."
  type        = string
}
variable "internal_domain" {
  description = "Name of the private DNS zone."
  type        = string
}
variable "certificate_arn" {
  description = "Certificate of the entry, valid for clickhouse.<internal domain>."
  type        = string
}
variable "private_ca_arn" {
  description = "Own certificate authority for connections between nodes."
  type        = string
}
variable "data_nodes" {
  description = "Copies of the data, each in its own zone."
  type        = number
  default     = 2
  validation {
    condition     = var.data_nodes >= 1 && var.data_nodes <= 3
    error_message = "Between 1 and 3 copies are possible."
  }
}
variable "data_instance_type" {
  description = "Size of a data server (ARM)."
  type        = string
}
variable "keeper_instance_type" {
  description = "Size of a keeper (ARM)."
  type        = string
}
variable "data_storage_gb" {
  description = "Data disk of each server."
  type        = number
}
variable "data_retention_days" {
  description = "Rows older than this are deleted."
  type        = number
}
variable "image" {
  description = "ClickHouse image in our own registry, by digest. The same image contains server and keeper."
  type        = string
}
variable "password_version" {
  description = "Increase by one to create new passwords, then replace the servers."
  type        = number
  default     = 1
}
variable "secret_prefix" {
  description = "Prefix of secret names."
  type        = string
}
variable "backup_tag" {
  description = "Value of the tag Backup on data disks."
  type        = string
}
variable "deletion_protection" {
  description = "Protect the entry against deletion."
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
variable "alarm_topic_arn" {
  description = "Topic for alarms."
  type        = string
}
