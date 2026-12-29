variable "organization_id" {
  description = "Only this organization may pull images."
  type        = string
}
variable "application_repositories" {
  description = "Image name to the subject of its GitHub repository: repo:<owner>@<number>/<repository>@<number>."
  type        = map(string)
  validation {
    condition     = alltrue([for subject in values(var.application_repositories) : can(regex("^repo:[^*@]+@[0-9]+/[^*@]+@[0-9]+$", subject))])
    error_message = "Expected repo:<owner>@<owner number>/<repository>@<repository number> without wildcards."
  }
}
variable "mirrored_images" {
  description = "Foreign images copied into our registry."
  type        = list(string)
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
