variable "regions" {
  description = "All regions used by the organization, including the main region."
  type        = list(string)
}
variable "receivers" {
  description = "Receivers of security alarms."
  type        = list(string)
}
