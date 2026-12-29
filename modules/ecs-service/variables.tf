variable "prefix" {
  description = "Prefix of names, for example ecom-production-eu."
  type        = string
}
variable "short_prefix" {
  description = "Short prefix for names with a limit of 32 characters."
  type        = string
}
variable "name" {
  description = "Name of the service."
  type        = string
}
variable "cluster_arn" {
  description = "ECS cluster."
  type        = string
}
variable "cluster_name" {
  description = "Name of the ECS cluster."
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
  description = "Subnets of the app tier."
  type        = list(string)
}
variable "s3_prefix_list_id" {
  description = "Addresses of S3."
  type        = string
}
variable "registry_account_id" {
  description = "Account with the image registry."
  type        = string
}
variable "image" {
  description = "Image by digest."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "Images are given by digest (name@sha256:...), never by tag."
  }
}
variable "command" {
  description = "Command that replaces the one of the image."
  type        = list(string)
  default     = null
}
variable "cpu" {
  description = "CPU units (1024 = 1 vCPU)."
  type        = number
}
variable "memory" {
  description = "Memory in MiB."
  type        = number
}
variable "port" {
  description = "Port of the container, above 1023. Null for workers."
  type        = number
  default     = null
  validation {
    condition     = var.port == null ? true : var.port > 1023
    error_message = "Own services use ports above 1023."
  }
}
variable "app_protocol" {
  description = "http or grpc, so that the internal proxy can measure requests."
  type        = string
  default     = "http"
}
variable "min_tasks" {
  description = "Lowest number of tasks."
  type        = number
}
variable "max_tasks" {
  description = "Highest number of tasks."
  type        = number
  validation {
    condition     = var.max_tasks >= var.min_tasks
    error_message = "The highest number of tasks must not be below the lowest."
  }
}
variable "single_instance" {
  description = "Exactly one task, for a scheduler."
  type        = bool
  default     = false
}
variable "cpu_target" {
  description = "Average CPU load that scaling aims at, in percent."
  type        = number
  default     = 60
}
variable "predictive_scaling" {
  description = "Add tasks before a repeating peak."
  type        = bool
  default     = false
}
variable "backlog_target" {
  description = "Waiting jobs per task that scaling aims at. Null if the service has no queue."
  type        = number
  default     = null
}
variable "spot_share" {
  description = "Percent of tasks above the minimum on cheaper capacity that can be interrupted."
  type        = number
  default     = 0
}
variable "office_hours" {
  description = "Cron expressions that start and stop the service. Null means always on."
  type = object({
    start    = string
    stop     = string
    timezone = string
  })
  default = null
}
variable "environment" {
  description = "Settings that are not secret."
  type        = map(string)
  default     = {}
}
variable "secrets" {
  description = "Name of the variable to ARN of the secret, optionally with the JSON key: arn:key::."
  type        = map(string)
  default     = {}
}
variable "task_policy_documents" {
  description = "IAM policies of the program in JSON."
  type        = list(string)
  default     = []
}
variable "internet_egress" {
  description = "The service calls external services."
  type        = bool
  default     = false
}
variable "dynamodb_prefix_list_id" {
  description = "Addresses of DynamoDB if the service uses it, otherwise null."
  type        = string
  default     = null
}
variable "uses_dynamodb" {
  description = "Open the firewall to DynamoDB."
  type        = bool
  default     = false
}
variable "writable_paths" {
  description = "Temporary folders that may be written."
  type        = list(string)
  default     = ["/tmp"]
}
variable "health_command" {
  description = "Health check inside the container."
  type        = list(string)
  default     = null
}
variable "load_balancer" {
  description = "Rule on a load balancer. Null for internal services and workers."
  type = object({
    listener_arn      = string
    arn_suffix        = string
    security_group_id = string
    priority          = number
    hosts             = list(string)
    paths             = list(string)
    health_path       = string
  })
  default = null
}
variable "network_target" {
  description = "Target group of a network load balancer that is created outside. Null for all other services."
  type = object({
    arn               = string
    security_group_id = string
  })
  default = null
}
variable "canary_percent" {
  description = "Share of the traffic for a new version during the first step. 0 switches to rolling deliveries."
  type        = number
  default     = 0
}
variable "bake_minutes" {
  description = "Observation time of each delivery step."
  type        = number
  default     = 10
}
variable "internal_dns_name" {
  description = "Name under which other services reach this one. Null if nobody calls it."
  type        = string
  default     = null
}
variable "service_connect" {
  description = "Settings for encrypted connections between services."
  type = object({
    namespace_arn  = string
    private_ca_arn = string
    kms_key_arn    = string
    tls_role_arn   = string
  })
}
variable "emergency_access" {
  description = "Permit a recorded session into the container. Only during an incident: claude/access-control.md."
  type        = bool
  default     = false
}
variable "alarm_topic_arn" {
  description = "Topic for alarms."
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
  description = "Retention of container output."
  type        = number
}
variable "security_group_id" {
  description = "Group of the service. Created outside, because databases and services refer to each other."
  type        = string
}

variable "sessions_log_arn" {
  description = "Log group that records emergency sessions."
  type        = string
}
