variable "name" {
  description = "Name of the cluster."
  type        = string
}
variable "vpc_id" {
  description = "Network."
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
variable "kafka_version" {
  description = "Kafka version with the suffix that selects KRaft."
  type        = string
  default     = "3.9.x.kraft"
}
variable "instance_type" {
  description = "Size of a broker."
  type        = string
}
variable "storage_gb" {
  description = "Initial storage per broker."
  type        = number
}
variable "max_storage_gb" {
  description = "Upper limit of automatic growth per broker."
  type        = number
}
variable "retention_hours" {
  description = "How long events are kept."
  type        = number
}
variable "topics" {
  description = "Topics and their number of partitions."
  type        = map(number)
}
variable "kms_key_arn" {
  description = "Key for data."
  type        = string
}
variable "logs_kms_key_arn" {
  description = "Key for log groups."
  type        = string
}
variable "log_retention_days" {
  description = "Retention of broker logs."
  type        = number
}
