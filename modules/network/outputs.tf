output "vpc_id" {
  description = "ID of the network."
  value       = aws_vpc.this.id
}

output "subnet_ids" {
  description = "Subnets by tier."
  value       = { for tier in keys(local.tiers) : tier => [for zone in range(local.az_count) : aws_subnet.this["${tier}-${zone}"].id] }
}

output "tier_cidrs" {
  description = "Address range by tier, used for VPN rules."
  value       = local.tier_cidrs
}

output "dns_server" {
  description = "Resolver of the network."
  value       = cidrhost(var.cidr, 2)
}

output "s3_prefix_list_id" {
  description = "Addresses of S3 for security group rules."
  value       = aws_vpc_endpoint.s3.prefix_list_id
}

output "dynamodb_prefix_list_id" {
  description = "Addresses of DynamoDB for security group rules."
  value       = aws_vpc_endpoint.dynamodb.prefix_list_id
}

output "nat_public_ips" {
  description = "Fixed outgoing addresses, given to banks and payment gateways for their allow lists."
  value       = [for eip in aws_eip.nat : eip.public_ip]
}

output "dns_firewall_rule_group_id" {
  description = "ID for the alarm on blocked names."
  value       = aws_route53_resolver_firewall_rule_group.this.id
}

output "nat_gateway_ids" {
  description = "NAT gateways for alarms on outgoing traffic."
  value       = { for zone, gateway in aws_nat_gateway.this : zone => gateway.id }
}
output "s3_endpoint_statements" {
  description = "Rules of the private way to S3, for tests."
  value       = data.aws_iam_policy_document.s3_endpoint.statement
}
