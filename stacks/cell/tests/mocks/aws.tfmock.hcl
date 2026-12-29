# Simulated answers where Terraform checks the form of a value.
mock_data "aws_iam_policy_document" {
  defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}", minified_json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
}
mock_data "aws_caller_identity" {
  defaults = { account_id = "111111111118" }
}
mock_data "aws_region" {
  defaults = { region = "eu-west-1" }
}
mock_data "aws_availability_zones" {
  defaults = { names = ["zone-a", "zone-b", "zone-c"], zone_ids = ["z1", "z2", "z3"] }
}
mock_data "aws_route53_zone" {
  defaults = { zone_id = "Z0000000000000000000" }
}
mock_data "aws_ssm_parameter" {
  defaults = { value = "ami-00000000000000000", insecure_value = "ami-00000000000000000" }
}
