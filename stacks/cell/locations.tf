# Connection with the other locations: claude/common-data.md.
#   directory   where a customer is at home; a copy of the table in every location
#   customers   the CRM of the home location answers the CRM of another one, over a private
#               connection (PrivateLink) that leads to one service only, never to a network
#   reports     totals of all locations for the central office, in one database
# Only open production locations are connected. Development and testing stand alone.
locals {
  is_open = contains(var.locations.open, var.cell)
  other_locations = local.is_open ? {
    for name in var.locations.open : name => {
      account_id = var.common.account_ids[var.cells[name].account]
      region     = var.common.regions[var.cells[name].account][0]
      host       = "customers.${name}.${var.common.domain}"
    } if name != var.cell
  } : {}
  customer_host = "customers.${local.base_domain}"
  # Locations whose address is already known.
  connected_locations = { for name, location in local.other_locations : name => location if contains(keys(var.customer_api_addresses), name) }
  # Services that look for customers in other locations.
  location_services = ["crm-api", "crm-web", "crm-worker"]
  uses_directory    = length(var.cells[var.cell].countries) > 0

  # Development and testing have a reporting database too, so that releases can be tried there.
  reports_cell = contains(var.locations.open, var.reports_cell) ? var.reports_cell : var.locations.open[0]
  has_reports  = var.environment != "production" || var.cell == local.reports_cell
  reports_exchange = local.uses_directory ? {
    bucket = "${var.common.project}-reports-exchange-${local.shared_id}"
    prefix = "${var.cell}/"
    } : {
    bucket = module.files.id
    prefix = "reports-exchange/${var.cell}/"
  }
  location_environment = merge(
    { LOCATION_APIS = jsonencode({ for name, location in local.connected_locations : name => "https://${location.host}" }) },
    local.uses_directory ? {
      DIRECTORY_TABLE    = "${var.common.project}-customer-directory"
      DIRECTORY_ROLE_ARN = local.directory_role_arn
    } : {},
  )
  directory_role_arn = "arn:aws:iam::${local.shared_id}:role/${var.common.project}-directory-${var.cell}"
}

data "aws_iam_policy_document" "directory" {
  statement {
    sid       = "CustomerDirectory"
    actions   = ["sts:AssumeRole"]
    resources = [local.directory_role_arn]
  }
}

data "aws_iam_policy_document" "reports" {
  statement {
    sid       = "AddOwnTotals"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.reports_exchange.bucket}/${local.reports_exchange.prefix}*"]
  }
  dynamic "statement" {
    for_each = local.has_reports ? [1] : []
    content {
      sid       = "ReadTotalsOfAllLocations"
      actions   = ["s3:GetObject", "s3:ListBucket"]
      resources = ["arn:aws:s3:::${local.reports_exchange.bucket}", "arn:aws:s3:::${local.reports_exchange.bucket}/*"]
    }
  }
}

# --- Answers for other locations ---------------------------------------------

resource "aws_security_group" "customer_api" {
  count  = length(local.other_locations) > 0 ? 1 : 0
  name   = "${local.prefix}-customer-api"
  vpc_id = module.network.vpc_id
  # No rule for incoming traffic: nobody inside this network needs the load balancer.
  # Traffic of the private connection is limited by allowed_principals below.
  description = "Load balancer for other locations"
  tags        = { Name = "${local.prefix}-customer-api" }
}

resource "aws_vpc_security_group_egress_rule" "customer_api" {
  count                        = length(local.other_locations) > 0 ? 1 : 0
  security_group_id            = aws_security_group.customer_api[0].id
  referenced_security_group_id = aws_security_group.service["crm-locations"].id
  description                  = "To the service for other locations"
  ip_protocol                  = "tcp"
  from_port                    = local.port
  to_port                      = local.port
}

resource "aws_lb" "customer_api" {
  count                            = length(local.other_locations) > 0 ? 1 : 0
  name                             = "${local.prefix}-customer-api"
  internal                         = true
  load_balancer_type               = "network"
  security_groups                  = [aws_security_group.customer_api[0].id]
  subnets                          = module.network.subnet_ids["access"]
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.protected

  enforce_security_group_inbound_rules_on_private_link_traffic = "off"

  access_logs {
    enabled = true
    bucket  = module.access_logs.id
    prefix  = "customer-api"
  }
}

resource "aws_lb_target_group" "customer_api" {
  count                = length(local.other_locations) > 0 ? 1 : 0
  name                 = "${local.prefix}-customer-api"
  port                 = local.port
  protocol             = "TCP"
  target_type          = "ip"
  vpc_id               = module.network.vpc_id
  preserve_client_ip   = false
  deregistration_delay = 60
  health_check {
    protocol = "HTTP"
    path     = "/healthz"
    matcher  = "200"
    interval = 15
  }
}

resource "aws_lb_listener" "customer_api" {
  count             = length(local.other_locations) > 0 ? 1 : 0
  load_balancer_arn = aws_lb.customer_api[0].arn
  port              = 443
  protocol          = "TLS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.regional.certificate_arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.customer_api[0].arn
  }
}

resource "aws_vpc_endpoint_service" "customer_api" {
  count                      = length(local.other_locations) > 0 ? 1 : 0
  network_load_balancer_arns = [aws_lb.customer_api[0].arn]
  acceptance_required        = false
  # Nobody except the accounts of the other open locations can connect.
  allowed_principals = [for location in values(local.other_locations) : "arn:aws:iam::${location.account_id}:root"]
  supported_regions  = distinct(concat([var.region], [for location in values(local.other_locations) : location.region]))
  tags               = { Name = "${local.prefix}-customer-api" }
}

resource "aws_cloudwatch_metric_alarm" "customer_api" {
  count               = length(local.other_locations) > 0 ? 1 : 0
  alarm_name          = "${local.prefix}-customer-api-unhealthy"
  alarm_description   = "Other locations get no answers about customers. Runbook: claude/runbooks.md#other-locations"
  namespace           = "AWS/NetworkELB"
  metric_name         = "HealthyHostCount"
  dimensions          = { LoadBalancer = aws_lb.customer_api[0].arn_suffix, TargetGroup = aws_lb_target_group.customer_api[0].arn_suffix }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [local.topics["critical"]]
  ok_actions          = [local.topics["critical"]]
}

# --- Questions to other locations --------------------------------------------

resource "aws_security_group" "other_locations" {
  name        = "${local.prefix}-other-locations"
  description = "Private connections to the CRM of other locations"
  vpc_id      = module.network.vpc_id
  tags        = { Name = "${local.prefix}-other-locations" }
}

resource "aws_vpc_security_group_ingress_rule" "other_locations" {
  for_each                     = toset(local.location_services)
  security_group_id            = aws_security_group.other_locations.id
  referenced_security_group_id = aws_security_group.service[each.key].id
  description                  = "From ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_endpoint" "other_locations" {
  for_each           = local.connected_locations
  vpc_id             = module.network.vpc_id
  vpc_endpoint_type  = "Interface"
  service_name       = var.customer_api_addresses[each.key]
  service_region     = each.value.region
  security_group_ids = [aws_security_group.other_locations.id]
  # Two data centers are enough: without this connection only questions about foreign customers fail.
  subnet_ids = slice(module.network.subnet_ids["endpoints"], 0, 2)
  tags       = { Name = "${local.prefix}-customers-${each.key}" }
}

# The name of the other location, valid only inside this network; its certificate fits.
resource "aws_route53_zone" "other_locations" {
  for_each = local.connected_locations
  name     = each.value.host
  comment  = "Private connection to the CRM of ${each.key}"
  vpc {
    vpc_id = module.network.vpc_id
  }
}

resource "aws_route53_record" "other_locations" {
  for_each = local.connected_locations
  zone_id  = aws_route53_zone.other_locations[each.key].zone_id
  name     = each.value.host
  type     = "A"
  alias {
    name                   = aws_vpc_endpoint.other_locations[each.key].dns_entry[0].dns_name
    zone_id                = aws_vpc_endpoint.other_locations[each.key].dns_entry[0].hosted_zone_id
    evaluate_target_health = false
  }
}
