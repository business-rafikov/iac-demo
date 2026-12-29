variable "vaults" {
  description = "One vault per protected cell, in the region of the cell."
  type = map(object({
    region         = string
    source_account = string
  }))
}
