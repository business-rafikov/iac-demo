# The only way for people to internal UIs, databases and servers.
# Login through IAM Identity Center (SAML, second factor); each group reaches only its tiers.
resource "aws_iam_saml_provider" "this" {
  name                   = "${var.name}-vpn"
  saml_metadata_document = var.saml_metadata_xml
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/${var.name}/vpn/connections"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn
}

resource "aws_cloudwatch_log_stream" "this" {
  name           = "connections"
  log_group_name = aws_cloudwatch_log_group.this.name
}

resource "aws_security_group" "this" {
  name        = "${var.name}-vpn-clients"
  description = "Connections of VPN users into the network"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-vpn-clients" }
}

resource "aws_vpc_security_group_egress_rule" "this" {
  security_group_id = aws_security_group.this.id
  description       = "Only inside the network; targets decide by their own groups"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "-1"
}

resource "aws_ec2_client_vpn_endpoint" "this" {
  description            = var.name
  vpc_id                 = var.vpc_id
  server_certificate_arn = var.server_certificate_arn
  client_cidr_block      = var.client_cidr
  security_group_ids     = [aws_security_group.this.id]
  dns_servers            = [var.dns_server]
  transport_protocol     = "udp"
  vpn_port               = 443

  # Only traffic to the internal network goes through the tunnel.
  split_tunnel                  = true
  session_timeout_hours         = 8
  disconnect_on_session_timeout = true
  self_service_portal           = "disabled"

  authentication_options {
    type              = "federated-authentication"
    saml_provider_arn = aws_iam_saml_provider.this.arn
  }

  client_login_banner_options {
    enabled     = true
    banner_text = "Internal network. Access is personal and recorded."
  }

  connection_log_options {
    enabled               = true
    cloudwatch_log_group  = aws_cloudwatch_log_group.this.name
    cloudwatch_log_stream = aws_cloudwatch_log_stream.this.name
  }

  tags = { Name = "${var.name}-vpn" }
}

resource "aws_ec2_client_vpn_network_association" "this" {
  count                  = var.zones
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this.id
  subnet_id              = var.subnet_ids[count.index]
}

locals {
  rules = merge([
    for group, access in var.groups : {
      for tier in access.tiers : "${group}-${tier}" => {
        group_id = access.group_id
        cidr     = var.tier_cidrs[tier]
        text     = "${group} to ${tier}"
      }
    }
  ]...)
}

resource "aws_ec2_client_vpn_authorization_rule" "this" {
  for_each               = local.rules
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this.id
  target_network_cidr    = each.value.cidr
  access_group_id        = each.value.group_id
  description            = each.value.text
}

# Everybody on the VPN needs the resolver of the network, and nothing else at that address.
resource "aws_ec2_client_vpn_authorization_rule" "dns" {
  client_vpn_endpoint_id = aws_ec2_client_vpn_endpoint.this.id
  target_network_cidr    = "${var.dns_server}/32"
  authorize_all_groups   = true
  description            = "DNS"
}

# --- Observation -------------------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "auth_failures" {
  alarm_name          = "${var.name}-vpn-authentication-failures"
  alarm_description   = "Many refused VPN logins. Runbook: claude/runbooks.md#vpn"
  namespace           = "AWS/ClientVPN"
  metric_name         = "AuthenticationFailures"
  dimensions          = { Endpoint = aws_ec2_client_vpn_endpoint.this.id }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 20
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
