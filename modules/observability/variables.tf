variable "name" {
  description = "Prefix of all names."
  type        = string
}
variable "label" {
  description = "Environment as the first word of every alarm, for example DEVELOPMENT or PRODUCTION-EU."
  type        = string
}
variable "always_on" {
  description = "False where databases and services stop outside working hours."
  type        = bool
}
variable "subscriptions" {
  description = "Receivers by level (critical, warning, business): e-mail or https address of the on-call service."
  type        = map(list(string))
}
variable "vpc_id" {
  description = "Network."
  type        = string
}
variable "vpc_cidr" {
  description = "Address range of the network."
  type        = string
}
variable "access_subnet_ids" {
  description = "Subnets of the access tier."
  type        = list(string)
}
variable "app_subnet_ids" {
  description = "Subnets of the app tier."
  type        = list(string)
}
variable "vpn_security_group_id" {
  description = "Group of VPN users."
  type        = string
}
variable "grafana_enabled" {
  description = "Managed Grafana is not offered in every region."
  type        = bool
}
variable "grafana_uses_nat" {
  description = "True where metrics and logs of AWS have no private endpoint."
  type        = bool
}

variable "grafana_groups" {
  description = "Groups of the identity service by Grafana role (ADMIN, EDITOR, VIEWER)."
  type        = map(list(string))
}
variable "database_identifiers" {
  description = "Primary databases and their size at the start in GB."
  type        = map(number)
}
variable "replica_identifiers" {
  description = "Read replicas."
  type        = list(string)
}
variable "database_max_connections" {
  description = "Highest number of connections of the databases."
  type        = number
}
variable "cache_nodes" {
  description = "Nodes of the cache."
  type        = list(string)
}
variable "kafka_cluster_name" {
  description = "Kafka cluster."
  type        = string
}
variable "distribution_ids" {
  description = "CloudFront distributions by purpose."
  type        = map(string)
}
variable "health_checks" {
  description = "Addresses checked from outside."
  type        = map(object({ host = string, path = string }))
}
variable "ai_hourly_token_limits" {
  description = "Token limit per hour and model."
  type        = map(object({ model_id = string, limit = number }))
}
variable "cluster_name" {
  description = "ECS cluster."
  type        = string
}
variable "service_names" {
  description = "Services shown on the overview."
  type        = list(string)
}
variable "alarms_kms_key_arn" {
  description = "Key for alarm topics."
  type        = string
}
variable "logs_kms_key_arn" {
  description = "Key for log groups."
  type        = string
}
variable "log_retention_days" {
  description = "Retention of logs."
  type        = number
}
