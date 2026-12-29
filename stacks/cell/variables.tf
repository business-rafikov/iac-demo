variable "cell" {
  description = "Name of the cell, also the first part of its public domain."
  type        = string
  validation {
    condition     = can(regex("^[a-z]{2,11}$", var.cell))
    error_message = "2 to 11 lower-case letters."
  }
}

variable "short_name" {
  description = "Short form for names with a length limit."
  type        = string
  validation {
    condition     = length(var.short_name) <= 4
    error_message = "At most 4 characters."
  }
}

variable "second_region" {
  description = "Region for the second copy of backups, in the same legal area."
  type        = string
}

variable "public_access" {
  description = "Customers may reach the site. Only true in production."
  type        = bool
  default     = false
  validation {
    condition     = !var.public_access || var.environment == "production"
    error_message = "Only production is public."
  }
}

variable "protected" {
  description = "Protect data against deletion and keep backups. True in production."
  type        = bool
}

variable "network" {
  description = "Addresses and connections of the cell."
  type = object({
    cidr                   = string
    nat_gateway_per_zone   = bool
    endpoint_zones         = number
    all_private_endpoints  = bool
    block_unlisted_domains = bool
    allowed_egress_domains = list(string)
  })
}

variable "vpn" {
  description = "VPN of the cell. Groups are keys of common.identity_groups."
  type = object({
    client_cidr        = string
    zones              = number
    saml_metadata_file = string
    group_tiers        = map(list(string))
  })
}

variable "edge" {
  description = "Public entry."
  type = object({
    price_class          = string
    origin_shield        = bool
    preview_cidrs        = optional(list(string), [])
    webhook_source_cidrs = optional(list(string), [])
    rate_limit           = optional(number, 3000)
    canary_percent       = number
    bake_minutes         = number
  })
}

variable "databases" {
  description = "MariaDB servers: crm, wordpress and evaluation."
  type = map(object({
    instance_class = string
    storage_gb     = number
    max_storage_gb = number
    multi_az       = bool
    replica_count  = number
  }))
  validation {
    condition     = toset(keys(var.databases)) == toset(["crm", "wordpress", "evaluation"])
    error_message = "Exactly crm, wordpress and evaluation are expected."
  }
}

variable "database_max_connections" {
  description = "max_connections of every database server."
  type        = number
}

variable "maintenance" {
  description = "Quiet hours of the cell, UTC."
  type = object({
    backup_window      = string
    maintenance_window = string
    backup_hour        = number
  })
}

variable "cache" {
  description = "Valkey."
  type = object({
    node_type = string
    nodes     = number
  })
}

variable "kafka" {
  description = "Amazon MSK."
  type = object({
    instance_type   = string
    storage_gb      = number
    max_storage_gb  = number
    retention_hours = number
  })
}

variable "clickhouse" {
  description = "ClickHouse on EC2."
  type = object({
    data_nodes           = number
    data_instance_type   = string
    keeper_instance_type = string
    data_storage_gb      = number
    data_retention_days  = number
  })
}

variable "services" {
  description = "Size and limits of each service. cpu in units (1024 = 1 vCPU), memory in MiB."
  type = map(object({
    cpu    = number
    memory = number
    min    = number
    max    = number
  }))
}

variable "images" {
  description = "Released image digests by repository: environments/<account>/releases.tfvars.json."
  type        = map(string)
}

variable "migration_images" {
  description = "Digests for database migrations, released one step before the services. Default: same as images."
  type        = map(string)
  default     = {}
}

variable "ai_models" {
  description = "The two AI models: inference profile ID, and the token limit per hour that raises an alarm at 80 %."
  type = map(object({
    model_id           = string
    hourly_token_limit = number
  }))
  validation {
    condition     = toset(keys(var.ai_models)) == toset(["a", "b"])
    error_message = "Exactly two models, a and b, are compared."
  }
  validation {
    condition = var.environment != "production" || alltrue([
      for model in values(var.ai_models) : !startswith(model.model_id, "global.")
    ])
    error_message = "Global inference profiles leave the legal area of the cell and are not permitted in production."
  }
}

variable "feature_flags" {
  description = "Features by country."
  type = map(object({
    description = string
    owner       = string
    remove_by   = string
    enabled     = bool
    countries   = list(string)
    percent     = number
  }))
  default = {}
}

variable "alarm_subscriptions" {
  description = "Receivers by level (critical, warning, business)."
  type        = map(list(string))
}

variable "grafana_enabled" {
  description = "Create Managed Grafana."
  type        = bool
  default     = true
}

variable "office_hours" {
  description = "Outside these hours services and databases are stopped. Null in production."
  type = object({
    start    = string
    stop     = string
    timezone = string
  })
  default = null
}

variable "log_retention_days" {
  description = "Retention of technical logs in CloudWatch."
  type        = number
}

variable "database_users_created" {
  description = "Set to true after the task db-bootstrap has run; switches password rotation on."
  type        = bool
  default     = false
}

variable "emergency_access_services" {
  description = "Services whose containers may be entered. Only during an incident, removed afterwards."
  type        = list(string)
  default     = []
}
