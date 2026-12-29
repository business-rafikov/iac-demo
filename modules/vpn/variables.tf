variable "name" {
  description = "Prefix of all names."
  type        = string
}

variable "vpc_id" {
  description = "Network that users enter."
  type        = string
}

variable "vpc_cidr" {
  description = "Address range of the network."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets of the access tier."
  type        = list(string)
}

variable "zones" {
  description = "Zones with a VPN attachment. Each one costs money; two or more survive the loss of a zone."
  type        = number
}

variable "client_cidr" {
  description = "Addresses for VPN clients. Must not overlap with any network; between /12 and /22."
  type        = string
}

variable "dns_server" {
  description = "Resolver of the network, so that internal names work."
  type        = string
}

variable "server_certificate_arn" {
  description = "Certificate of the VPN endpoint."
  type        = string
}

variable "saml_metadata_xml" {
  description = "Metadata of the SAML application for the VPN in IAM Identity Center."
  type        = string
  validation {
    condition     = strcontains(var.saml_metadata_xml, "EntityDescriptor")
    error_message = "This is not SAML metadata. Export it from the VPN application in IAM Identity Center."
  }
}

variable "tier_cidrs" {
  description = "Address range by tier."
  type        = map(string)
}

variable "groups" {
  description = "Groups of the identity service and the tiers they may reach."
  type = map(object({
    group_id = string
    tiers    = list(string)
  }))
}

variable "alarm_topic_arn" {
  description = "Topic for alarms."
  type        = string
}

variable "log_retention_days" {
  description = "Retention of the connection log."
  type        = number
}

variable "logs_kms_key_arn" {
  description = "Key for log groups."
  type        = string
}
