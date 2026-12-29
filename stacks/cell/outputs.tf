output "public_hosts" {
  description = "Public names of the cell."
  value       = local.public_hosts
}
output "internal_addresses" {
  description = "Internal UIs, reachable through the VPN."
  value = {
    crm        = "https://crm.${local.internal_domain}"
    wordpress  = "https://wordpress.${local.internal_domain}/wp-admin/"
    grafana    = module.observability.grafana_url
    clickhouse = module.clickhouse.url
  }
}
output "vpn_endpoint_id" {
  description = "For exporting the client profile."
  value       = module.vpn.endpoint_id
}
output "outgoing_addresses" {
  description = "Fixed addresses for allow lists of banks and payment gateways."
  value       = module.network.nat_public_ips
}
output "one_time_tasks" {
  description = "Values for scripts/run-task.sh."
  value = {
    cluster        = aws_ecs_cluster.this.name
    subnets        = module.network.subnet_ids["app"]
    security_group = aws_security_group.operations.id
    tasks          = sort(keys(local.tasks))
  }
}
output "grafana" {
  description = "Values for the stack grafana."
  value = {
    url                = module.observability.grafana_url
    prometheus_url     = module.observability.prometheus_query_url
    clickhouse_host    = module.clickhouse.host
    clickhouse_secret  = module.clickhouse.secret_arns["grafana"]
    kafka_cluster_name = module.kafka.cluster_name
  }
}
output "alarm_senders" {
  description = "Sender names of alarm e-mails, for filters in the mail program."
  value       = module.observability.alarm_senders
}
output "customer_api_address" {
  description = "Private address for other locations. Enter it in config/cells.tfvars. Null if this location is closed or not production."
  value       = one(aws_vpc_endpoint_service.customer_api[*].service_name)
}
