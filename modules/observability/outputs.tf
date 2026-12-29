output "topic_arns" {
  description = "Alarm topics by level."
  value       = { for level, topic in aws_sns_topic.this : level => topic.arn }
}
output "prometheus_write_url" {
  description = "Address for writing metrics."
  value       = "${aws_prometheus_workspace.this.prometheus_endpoint}api/v1/remote_write"
}
output "prometheus_query_url" {
  description = "Address for reading metrics."
  value       = aws_prometheus_workspace.this.prometheus_endpoint
}
output "prometheus_arn" {
  description = "Metrics store."
  value       = aws_prometheus_workspace.this.arn
}
output "grafana_url" {
  description = "Address of Grafana, reachable through the VPN."
  value       = var.grafana_enabled ? "https://${aws_grafana_workspace.this[0].endpoint}" : null
}
output "grafana_security_group_id" {
  description = "Source group of queries from Grafana."
  value       = aws_security_group.grafana.id
}

output "alarm_senders" {
  description = "Sender names of alarm e-mails by level."
  value       = local.senders
}

output "channel_topics" {
  description = "All alarm topics with region and level, for messenger and on-call service."
  value = merge(
    { for level, topic in aws_sns_topic.this : level => { arn = topic.arn, region = data.aws_region.current.region, level = level } },
    { for level, topic in aws_sns_topic.global : "${level}-global" => { arn = topic.arn, region = "us-east-1", level = level } },
  )
}
output "alert_rules" {
  description = "Rules on metrics of applications, for tests."
  value       = aws_prometheus_rule_group_namespace.this.data
}

output "grafana_ways_to_aws" {
  description = "Rules for queries that leave through NAT, for tests."
  value       = aws_vpc_security_group_egress_rule.grafana_aws[*].cidr_ipv4
}
