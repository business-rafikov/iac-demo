output "name_servers" {
  description = "Enter these at the registrar of the domain."
  value       = aws_route53_zone.this.name_servers
}
output "ds_record" {
  description = "Enter this at the registrar to finish DNSSEC."
  value       = aws_route53_key_signing_key.this.ds_record
}
output "push_role_arns" {
  description = "Roles for the pipelines of application repositories."
  value       = { for name, role in aws_iam_role.push : name => role.arn }
}
