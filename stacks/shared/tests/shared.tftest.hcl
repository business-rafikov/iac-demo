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
run "everything_from_one_location" {
  command = plan
  variables {
    locations = { open = ["au"], still_served_by = {} }
  }
  assert {
    condition     = toset(values(local.countries)) == toset(["au"]) && local.default_cell == "au" && local.catalog_owner == "au"
    error_message = "All countries belong to the only open cell."
  }
  assert {
    condition     = toset(keys(aws_iam_role.dns)) == toset(keys(var.cells))
    error_message = "A closed cell must still be able to remove its names in DNS."
  }
}
run "country_by_country" {
  command = plan
  variables {
    locations = { open = ["eu", "us"], still_served_by = { US = "eu" } }
  }
  assert {
    condition     = local.countries["US"] == "eu" && local.countries["CA"] == "us" && local.countries["NZ"] == "eu" && local.countries["DE"] == "eu"
    error_message = "Only countries whose customers have moved go to the new cell."
  }
}
run "refuses_a_closed_cell" {
  command = plan
  variables {
    locations = { open = ["eu"], still_served_by = { US = "au" } }
  }
  expect_failures = [var.locations]
}
