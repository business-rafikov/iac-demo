variable "organization_id" {
  description = "Only this organization may pull images."
  type        = string
}
variable "infrastructure_images" {
  description = "Images that this repository (common.github) may push."
  type        = list(string)
}
variable "pushers" {
  description = "Application repositories of the same GitHub owner: name, unchangeable number and the images that each may push."
  type = map(object({
    repository    = string
    repository_id = string
    images        = list(string)
  }))
  validation {
    condition = alltrue([for pusher in values(var.pushers) :
      can(regex("^[A-Za-z0-9._-]+$", pusher.repository)) && can(regex("^[0-9]+$", pusher.repository_id))
    ])
    error_message = "Expected the exact name and number of a repository without wildcards."
  }
  validation {
    condition     = !contains(keys(var.pushers), "infrastructure")
    error_message = "The name infrastructure belongs to this repository."
  }
}
variable "cell_regions" {
  description = "Regions that receive copies of images."
  type        = list(string)
}
variable "cells" {
  description = "Cells: account and the countries they serve. Cells without countries are not public."
  type = map(object({
    account   = string
    countries = list(string)
  }))
}
variable "default_cell" {
  description = "Cell for all other countries."
  type        = string
}
variable "catalog_owner" {
  description = "Cell whose CRM maintains the catalog."
  type        = string
}
variable "security_contact" {
  description = "Address for reports on certificates."
  type        = string
}
variable "sends_mail" {
  description = "True after a mail service is set up with its own SPF, DKIM and DMARC entries."
  type        = bool
  default     = false
}
