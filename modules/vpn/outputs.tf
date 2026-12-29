output "security_group_id" {
  description = "Source group of all VPN users, used in the rules of targets."
  value       = aws_security_group.this.id
}

output "endpoint_id" {
  description = "ID of the VPN endpoint, needed to export the client profile."
  value       = aws_ec2_client_vpn_endpoint.this.id
}
