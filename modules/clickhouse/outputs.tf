output "url" {
  description = "Address of ClickHouse."
  value       = "https://${aws_route53_record.entry.name}:8443"
}
output "host" {
  description = "Host name of ClickHouse."
  value       = aws_route53_record.entry.name
}
output "secret_arns" {
  description = "Secrets by user."
  value       = { for name, secret in aws_secretsmanager_secret.user : name => secret.arn }
}
