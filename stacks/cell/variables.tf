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

variable "networks" {
  description = "Private addresses of all environments: config/networks.tfvars."
  type        = map(object({ servers = string, vpn_clients = string }))
  validation {
    condition     = alltrue([for network in values(var.networks) : can(cidrhost(network.servers, 0)) && can(cidrhost(network.vpn_clients, 0)) && endswith(network.servers, "/16")])
    error_message = "Expected ranges such as 10.10.0.0/16; servers need a /16."
  }
  validation {
    condition = length(distinct([
      for range in flatten([for network in values(var.networks) : [network.servers, network.vpn_clients]]) : join(".", slice(split(".", range), 0, 2))
    ])) == 2 * length(var.networks)
    error_message = "Two ranges overlap: each needs its own first two numbers, for example 10.60 and 10.160."
  }
}

variable "network" {
  description = "Connections of the cell to the outside and to AWS."
  type = object({
    nat_gateway_per_zone   = bool
    endpoint_zones         = number
    all_private_endpoints  = bool
    block_unlisted_domains = bool
  })
}

variable "allowed_domains" {
  description = "Foreign names that servers may call: config/domains.tfvars. By purpose, for all environments or only for one account."
  type = object({
    everywhere = map(list(string))
    only       = optional(map(map(list(string))), {})
  })
  validation {
    condition = alltrue([
      for name in flatten([values(var.allowed_domains.everywhere), [for lists in values(var.allowed_domains.only) : values(lists)]]) :
      can(regex("^([*][.])?([a-z0-9]([a-z0-9-]*[a-z0-9])?[.])+[a-z][a-z0-9-]*[a-z0-9]$", name))
    ])
    error_message = "Only names such as api.example.org or *.example.org: no https://, no path, no port."
  }
  validation {
    condition     = alltrue([for account in keys(var.allowed_domains.only) : contains(keys(var.common.account_ids), account)])
    error_message = "allowed_domains.only contains an unknown account."
  }
}

variable "vpn" {
  description = "VPN of the cell. Groups are keys of common.identity_groups."
  type = object({
    zones       = number
    group_tiers = map(list(string))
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
  description = "MariaDB servers: crm, wordpress, evaluation, and reports in one cell."
  type = map(object({
    instance_class = string
    storage_gb     = number
    max_storage_gb = number
    multi_az       = bool
    replica_count  = number
  }))
  validation {
    condition     = toset(keys(var.databases)) == toset(["crm", "wordpress", "evaluation", "reports"])
    error_message = "Exactly crm, wordpress, evaluation and reports are expected."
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
  description = "Released image digests by repository: config/environments/<account>/releases.tfvars.json."
  type        = map(string)
}

variable "migration_images" {
  description = "Digests for database migrations, released one step before the services. Default: same as images."
  type        = map(string)
  default     = {}
}

variable "ai" {
  description = "The two AI models, where they process data, and the token limit per hour that raises an alarm at 80 %: config/ai-models.tfvars."
  type = object({
    models              = map(string)
    only                = optional(map(map(string)), {})
    areas               = map(string)
    hourly_token_limits = object({ production = map(number), other = map(number) })
  })
  validation {
    condition     = toset(keys(var.ai.models)) == toset(["a", "b"])
    error_message = "Exactly two models, a and b, are compared."
  }
  validation {
    condition = alltrue([for account, models in var.ai.only :
      contains(keys(var.common.account_ids), account) && length(setsubtract(keys(models), ["a", "b"])) == 0
    ])
    error_message = "ai.only contains an unknown account or a model other than a and b."
  }
  validation {
    condition = alltrue([
      for name in concat(values(var.ai.models), flatten([for models in values(var.ai.only) : values(models)])) :
      !can(regex("^(eu|us|au|apac|global)[.]", name))
    ])
    error_message = "Enter the name of a model without its area; the area comes from ai.areas."
  }
  validation {
    condition     = contains(["eu", "us", "au", "apac", "global"], lookup(var.ai.areas, var.account, ""))
    error_message = "ai.areas needs eu, us, au, apac or global for this account."
  }
  validation {
    condition     = var.environment != "production" || lookup(var.ai.areas, var.account, "") != "global"
    error_message = "Worldwide processing leaves the legal area of the cell and is not permitted in production."
  }
  validation {
    condition     = alltrue([for limits in values(var.ai.hourly_token_limits) : toset(keys(limits)) == toset(["a", "b"]) && alltrue([for limit in values(limits) : limit > 0])])
    error_message = "Both models need a limit of tokens greater than 0."
  }
}

variable "cells" {
  description = "All cells: account and the countries they serve, config/cells.tfvars."
  type        = map(object({ account = string, countries = list(string) }))
  validation {
    condition     = try(var.cells[var.cell].account, "") == var.account
    error_message = "This cell is missing in config/cells.tfvars or belongs to another account."
  }
}

variable "locations" {
  description = "Open locations: config/locations.tfvars."
  type        = object({ open = list(string), still_served_by = map(string) })
}

variable "reports_cell" {
  description = "Cell with the reporting database, if it is open; otherwise the first open one."
  type        = string
}

variable "customer_api_addresses" {
  description = "Private addresses of the CRM in the open locations: config/cells.tfvars."
  type        = map(string)
  default     = {}
  validation {
    condition = alltrue([for cell, address in var.customer_api_addresses :
      try(startswith(address, "com.amazonaws.vpce.${var.common.regions[var.cells[cell].account][0]}.vpce-svc-"), false)
    ])
    error_message = "Expected com.amazonaws.vpce.<region of this cell>.vpce-svc-<number>, the output customer_api_address."
  }
}

# Used only by the stack shared; declared because both read the same file.
# tflint-ignore: terraform_unused_declarations
variable "default_cell" {
  description = "Cell for all other countries."
  type        = string
  default     = null
}
# tflint-ignore: terraform_unused_declarations
variable "catalog_owner" {
  description = "Cell whose CRM maintains the catalog."
  type        = string
  default     = null
}

variable "feature_flags" {
  description = "Features by environment and country: config/feature-flags.tfvars."
  type = map(object({
    description = string
    owner       = string
    remove_by   = string
    environments = optional(map(object({
      percent   = number
      countries = optional(list(string), [])
    })), {})
  }))
  default = {}
  validation {
    condition     = alltrue([for flag in values(var.feature_flags) : length(setsubtract(keys(flag.environments), keys(var.networks))) == 0])
    error_message = "A feature names an unknown environment."
  }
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

# Set by scripts/tf.sh. Ephemeral: it is not kept in the plan and differs when the plan is applied.
variable "dns_access" {
  description = "Role for public names: read for plan, change for apply."
  type        = string
  default     = "change"
  ephemeral   = true
  validation {
    condition     = contains(["read", "change"], var.dns_access)
    error_message = "read or change."
  }
}
