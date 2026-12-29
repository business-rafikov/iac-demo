mock_provider "aws" {
  source = "./tests/mocks"
}
run "plan" {
  command = plan
}
