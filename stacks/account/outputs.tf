output "state_bucket" {
  description = "Bucket for environments/<account>/backend.hcl."
  value       = module.state.id
}
output "pipeline_role_arns" {
  description = "Roles for GitHub Actions."
  value       = { for name, role in aws_iam_role.pipeline : name => role.arn }
}
