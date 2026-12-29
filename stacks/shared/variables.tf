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
variable "cells" {
  description = "Cells: account and the countries they serve. Cells without countries are not public."
  type = map(object({
    account   = string
    countries = list(string)
  }))
}
variable "locations" {
  description = "Production cells to which visitors are sent, and countries that another cell still serves: scripts/locations.py."
  type = object({
    open            = list(string)
    still_served_by = map(string)
  })
  validation {
    condition     = length(var.locations.open) > 0 && alltrue([for cell in var.locations.open : length(try(var.cells[cell].countries, [])) > 0])
    error_message = "At least one cell has to be open, and only cells with countries can be."
  }
  validation {
    condition     = length(setsubtract(values(var.locations.still_served_by), var.locations.open)) == 0
    error_message = "A country can be served only by an open cell."
  }
  validation {
    condition     = length(setsubtract(keys(var.locations.still_served_by), flatten([for cell in values(var.cells) : cell.countries]))) == 0
    error_message = "Only countries from the list of a cell can be in still_served_by."
  }
}
variable "default_cell" {
  description = "Cell for all other countries, if it is open; otherwise the first open one."
  type        = string
}
variable "catalog_owner" {
  description = "Cell whose CRM maintains the catalog, if it is open; otherwise the first open one."
  type        = string
}
variable "reports_cell" {
  description = "Cell with the reporting database, if it is open; otherwise the first open one."
  type        = string
}
# Used only by the stack cell; declared because both read the same file.
# tflint-ignore: terraform_unused_declarations
variable "customer_api_addresses" {
  description = "Private addresses between the locations: config/cells.tfvars."
  type        = map(string)
  default     = {}
}
variable "directory_limits" {
  description = "Upper limit of requests to the customer directory in each region."
  type        = object({ reads_per_second = number, writes_per_second = number })
}
variable "sends_mail" {
  description = "True after a mail service is set up with its own SPF, DKIM and DMARC entries."
  type        = bool
  default     = false
}
