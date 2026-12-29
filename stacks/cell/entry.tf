# Two load balancers without public addresses: "edge" behind CloudFront for customers and
# webhooks, "access" behind the VPN for internal UIs.
data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "lb" {
  for_each    = { edge = "Requests from CloudFront", access = "Internal UIs for VPN users" }
  name        = "${local.prefix}-lb-${each.key}"
  description = each.value
  vpc_id      = module.network.vpc_id
  tags        = { Name = "${local.prefix}-lb-${each.key}" }
}

resource "aws_vpc_security_group_ingress_rule" "lb_edge" {
  security_group_id = aws_security_group.lb["edge"].id
  description       = "HTTPS from CloudFront"
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "lb_access" {
  security_group_id            = aws_security_group.lb["access"].id
  description                  = "HTTPS from the VPN"
  referenced_security_group_id = module.vpn.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

# Development and testing are seen by the team through the VPN, not through the internet.
resource "aws_vpc_security_group_ingress_rule" "lb_edge_preview" {
  count                        = var.public_access ? 0 : 1
  security_group_id            = aws_security_group.lb["edge"].id
  description                  = "Preview of a site that is not public"
  referenced_security_group_id = module.vpn.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "lb" {
  for_each          = aws_security_group.lb
  security_group_id = each.value.id
  description       = "To containers"
  cidr_ipv4         = module.network.tier_cidrs["app"]
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
}

resource "aws_lb" "this" {
  for_each = aws_security_group.lb

  name                       = "${local.prefix}-${each.key}"
  internal                   = true
  load_balancer_type         = "application"
  security_groups            = [each.value.id]
  subnets                    = module.network.subnet_ids[each.key]
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "strictest"
  enable_deletion_protection = var.protected
  idle_timeout               = 60

  access_logs {
    enabled = true
    bucket  = module.access_logs.id
    prefix  = each.key
  }
}

resource "aws_lb_listener" "this" {
  for_each          = aws_lb.this
  load_balancer_arn = each.value.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.regional.certificate_arn

  # Unknown names and paths get nothing.
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
}

# Second layer behind the firewall of CloudFront. The public WordPress containers also
# refuse /wp-admin by themselves (WP_ADMIN_ENABLED=false).
resource "aws_lb_listener_rule" "internal_pages" {
  listener_arn = aws_lb_listener.this["edge"].arn
  priority     = 5
  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
  condition {
    path_pattern {
      values = ["/wp-login.php*", "/xmlrpc.php*"]
    }
  }
}

module "edge" {
  source = "../../modules/edge"

  name                     = local.prefix
  region                   = var.region
  base_domain              = local.base_domain
  certificate_arn          = aws_acm_certificate_validation.edge.certificate_arn
  load_balancer_arn        = aws_lb.this["edge"].arn
  load_balancer_dns_name   = aws_lb.this["edge"].dns_name
  media_bucket_domain_name = module.media.regional_domain_name
  origin_shield            = var.edge.origin_shield
  price_class              = var.edge.price_class
  public_access            = var.public_access
  preview_cidrs            = var.edge.preview_cidrs
  webhook_source_cidrs     = var.edge.webhook_source_cidrs
  rate_limit               = var.edge.rate_limit
  log_retention_days       = var.log_retention_days
}

# --- DNS ---------------------------------------------------------------------

locals {
  # Fixed keys: names must be known before CloudFront exists.
  public_hosts = {
    website  = local.base_domain
    api      = "api.${local.base_domain}"
    webhooks = "hooks.${local.base_domain}"
  }
}

resource "aws_route53_record" "public" {
  provider = aws.dns
  for_each = merge([
    for name, host in local.public_hosts : {
      "${name}-A"    = { name = name, host = host, type = "A" }
      "${name}-AAAA" = { name = name, host = host, type = "AAAA" }
    }
  ]...)
  zone_id = data.aws_route53_zone.public.zone_id
  name    = each.value.host
  type    = each.value.type
  alias {
    name                   = module.edge.hosts[each.value.name].target
    zone_id                = module.edge.hosts[each.value.name].zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "internal" {
  for_each = toset(["crm", "wordpress"])
  zone_id  = aws_route53_zone.internal.zone_id
  name     = "${each.key}.${local.internal_domain}"
  type     = "A"
  alias {
    name                   = aws_lb.this["access"].dns_name
    zone_id                = aws_lb.this["access"].zone_id
    evaluate_target_health = false
  }
}

# On the VPN the names of a site that is not public lead directly to the load balancer.
resource "aws_route53_zone" "preview" {
  count   = var.public_access ? 0 : 1
  name    = local.base_domain
  comment = "Preview through the VPN"
  vpc {
    vpc_id = module.network.vpc_id
  }
}

resource "aws_route53_record" "preview" {
  for_each = var.public_access ? {} : local.public_hosts
  zone_id  = aws_route53_zone.preview[0].zone_id
  name     = each.value
  type     = "A"
  alias {
    name                   = aws_lb.this["edge"].dns_name
    zone_id                = aws_lb.this["edge"].zone_id
    evaluate_target_health = false
  }
}
