output "account_ids" {
  description = "For common.account_ids in environments/common.tfvars."
  value       = { for name, account in aws_organizations_account.this : name => account.id }
}
output "identity_groups" {
  description = "For common.identity_groups in environments/common.tfvars."
  value       = { for name, group in aws_identitystore_group.this : name => group.group_id }
}
output "organization_id" {
  description = "For organization_id in shared, log-archive and backup."
  value       = aws_organizations_organization.this.id
}
