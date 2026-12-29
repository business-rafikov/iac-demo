variable "name" {
  description = "Prefix of all names."
  type        = string
}
variable "region" {
  description = "Region of the cell; also the place of the central cache (Origin Shield)."
  type        = string
}
variable "base_domain" {
  description = "Domain of the cell, for example eu.example.com."
  type        = string
}
variable "certificate_arn" {
  description = "Certificate in us-east-1 for the domain and *.domain."
  type        = string
}
variable "load_balancer_arn" {
  description = "Internal load balancer behind CloudFront."
  type        = string
}
variable "load_balancer_dns_name" {
  description = "Name of the internal load balancer."
  type        = string
}
variable "media_bucket_domain_name" {
  description = "Bucket with images and video."
  type        = string
}
variable "origin_shield" {
  description = "Additional central cache in the region of the cell."
  type        = bool
}
variable "price_class" {
  description = "Which CloudFront locations are used. PriceClass_All includes Australia and New Zealand."
  type        = string
}
variable "public_access" {
  description = "True for production. Otherwise only webhooks and preview_cidrs pass."
  type        = bool
}
variable "preview_cidrs" {
  description = "Addresses that may see a site that is not public."
  type        = list(string)
  default     = []
}
variable "webhook_source_cidrs" {
  description = "Published addresses of banks and payment gateways. Empty permits all sources."
  type        = list(string)
  default     = []
}
variable "rate_limit" {
  description = "Requests per address in 5 minutes."
  type        = number
  default     = 3000
}
variable "sensitive_rate_limit" {
  description = "Requests per address in 5 minutes for login, checkout and assistant."
  type        = number
  default     = 100
}
variable "log_retention_days" {
  description = "Retention of the firewall log."
  type        = number
}
