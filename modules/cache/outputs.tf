output "address" {
  description = "Address of the primary node."
  value       = aws_elasticache_replication_group.this.primary_endpoint_address
}
output "secret_arn" {
  description = "Secret with the access token."
  value       = aws_secretsmanager_secret.this.arn
}
output "replication_group_id" {
  description = "ID for alarms."
  value       = aws_elasticache_replication_group.this.id
}
output "member_clusters" {
  description = "Names of the nodes for alarms."
  value       = [for index in range(var.nodes) : format("%s-%03d", var.name, index + 1)]
}
