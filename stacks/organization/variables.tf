variable "accounts" {
  description = "Member accounts. unit is foundation, development or production; regions limits the account."
  type = map(object({
    email   = string
    unit    = string
    regions = list(string)
  }))
}
variable "security_regions" {
  description = "Regions with detection of attacks."
  type        = list(string)
}
