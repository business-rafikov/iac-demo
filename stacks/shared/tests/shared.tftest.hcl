mock_provider "aws" {
  source = "./tests/mocks"
}
run "shared" {
  command = plan
  assert {
    condition     = length(local.countries) == sum([for cell in values(var.cells) : length(cell.countries)])
    error_message = "A country belongs to two cells."
  }
  assert {
    condition     = alltrue([for repository in values(aws_ecr_repository.this) : repository.image_tag_mutability == "IMMUTABLE"])
    error_message = "Released images must not change."
  }
}
