variable "name" {
  description = "Prefix of all names."
  type        = string
}

variable "cidr" {
  description = "Address range of the network. Must be a /16 that no other cell uses."
  type        = string
  validation {
    condition     = can(cidrhost(var.cidr, 0)) && endswith(var.cidr, "/16")
    error_message = "The address range must be a valid /16."
  }
}

variable "nat_gateway_per_zone" {
  description = "One NAT gateway per zone (production) or a single one (cheaper)."
  type        = bool
}

variable "interface_endpoints" {
  description = "AWS services reached through private endpoints."
  type        = list(string)
}

variable "endpoint_zones" {
  description = "Number of zones in which each endpoint has an address."
  type        = number
}

variable "internal_domain" {
  description = "Private domain of the cell."
  type        = string
}

variable "allowed_egress_domains" {
  description = "Foreign names that servers may resolve, for example *.stripe.com."
  type        = list(string)
}

variable "block_unlisted_domains" {
  description = "Block names that are not on the list. False only records them, for the first weeks."
  type        = bool
}

variable "flow_log_traffic" {
  description = "ALL, ACCEPT or REJECT."
  type        = string
  default     = "REJECT"
}

variable "log_retention_days" {
  description = "Retention of network logs."
  type        = number
}

variable "logs_kms_key_arn" {
  description = "Key for log groups."
  type        = string
}

variable "dynamodb_tables" {
  description = "ARNs of the tables that can be reached from this network."
  type        = list(string)
}

variable "organization_id" {
  description = "AWS organization whose roles may use the private way to these tables."
  type        = string
}
