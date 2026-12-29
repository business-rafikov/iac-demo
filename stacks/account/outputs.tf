output "state_bucket" {
  description = "Bucket with the Terraform state of this account."
  value       = module.state.id
}
output "pipeline_role_arns" {
  description = "Roles for GitHub Actions."
  value       = { for name, role in aws_iam_role.pipeline : name => role.arn }
}
