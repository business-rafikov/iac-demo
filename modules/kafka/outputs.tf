output "arn" {
  description = "ARN of the cluster."
  value       = aws_msk_cluster.this.arn
}
output "cluster_name" {
  description = "Name for alarms."
  value       = aws_msk_cluster.this.cluster_name
}
output "bootstrap_brokers" {
  description = "Addresses of the brokers with IAM login."
  value       = aws_msk_cluster.this.bootstrap_brokers_sasl_iam
}
output "topic_arn_prefix" {
  description = "Prefix of topic ARNs for IAM policies."
  value       = replace(aws_msk_cluster.this.arn, ":cluster/", ":topic/")
}
output "group_arn_prefix" {
  description = "Prefix of consumer group ARNs for IAM policies."
  value       = replace(aws_msk_cluster.this.arn, ":cluster/", ":group/")
}
