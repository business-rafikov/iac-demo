# Topics, metrics store, Grafana and alarms of one cell.
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # critical: wakes the on-call person. warning: read during working hours.
  # business: also goes to L2 support.
  levels = toset(["critical", "warning", "business"])
  # AWS shows the display name of a topic as the sender of its e-mails.
  senders = { for level in local.levels : level => "${var.label} ${level} alarm" }
}

# --- Ways of alarms ----------------------------------------------------------

resource "aws_sns_topic" "this" {
  for_each          = local.levels
  name              = "${var.name}-${each.key}"
  display_name      = local.senders[each.key]
  kms_master_key_id = var.alarms_kms_key_arn
}

data "aws_iam_policy_document" "topic" {
  for_each = local.levels
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.this[each.key].arn]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com", "events.amazonaws.com", "aps.amazonaws.com"]
    }
    condition {
      test     = "StringEqualsIfExists"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "this" {
  for_each = local.levels
  arn      = aws_sns_topic.this[each.key].arn
  policy   = data.aws_iam_policy_document.topic[each.key].json
}

locals {
  subscriptions = merge([
    for level, targets in var.subscriptions : {
      for target in targets : "${level}-${target}" => { level = level, target = target }
    }
  ]...)
}

resource "aws_sns_topic_subscription" "this" {
  for_each  = local.subscriptions
  topic_arn = aws_sns_topic.this[each.value.level].arn
  protocol  = startswith(each.value.target, "https://") ? "https" : "email"
  endpoint  = each.value.target
}

# CloudFront and Route 53 report only in us-east-1.
resource "aws_sns_topic" "global" {
  for_each          = toset(["critical", "warning"])
  region            = "us-east-1"
  name              = "${var.name}-${each.key}-global"
  display_name      = local.senders[each.key]
  kms_master_key_id = "alias/${var.name}-alarms-global"
  depends_on        = [aws_kms_alias.global]
}

data "aws_iam_policy_document" "global_key" {
  statement {
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "global" {
  region              = "us-east-1"
  description         = "${var.name} alarms in us-east-1"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.global_key.json
}

resource "aws_kms_alias" "global" {
  region        = "us-east-1"
  name          = "alias/${var.name}-alarms-global"
  target_key_id = aws_kms_key.global.key_id
}

resource "aws_sns_topic_subscription" "global" {
  for_each  = { for key, subscription in local.subscriptions : key => subscription if contains(["critical", "warning"], subscription.level) }
  region    = "us-east-1"
  topic_arn = aws_sns_topic.global[each.value.level].arn
  protocol  = startswith(each.value.target, "https://") ? "https" : "email"
  endpoint  = each.value.target
}

# --- Metrics of applications (OpenTelemetry -> Prometheus) -------------------

resource "aws_cloudwatch_log_group" "prometheus" {
  name              = "/aws/vendedlogs/prometheus/${var.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn
}

resource "aws_prometheus_workspace" "this" {
  alias = var.name
  logging_configuration {
    log_group_arn = "${aws_cloudwatch_log_group.prometheus.arn}:*"
  }
}

resource "aws_prometheus_rule_group_namespace" "this" {
  name         = "platform"
  workspace_id = aws_prometheus_workspace.this.id
  data         = templatefile("${path.module}/rules.yaml.tftpl", { always_on = var.always_on })
}

resource "aws_prometheus_alert_manager_definition" "this" {
  workspace_id = aws_prometheus_workspace.this.id
  definition = templatefile("${path.module}/alertmanager.yaml.tftpl", {
    label  = var.label
    region = data.aws_region.current.region
    topics = { for level, topic in aws_sns_topic.this : level => topic.arn }
  })
}

# --- Grafana, reachable only through the VPN ---------------------------------

resource "aws_security_group" "grafana_endpoint" {
  count       = var.grafana_enabled ? 1 : 0
  name        = "${var.name}-grafana-endpoint"
  description = "Entry of Grafana for VPN users"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-grafana-endpoint" }
}

resource "aws_vpc_security_group_ingress_rule" "grafana_endpoint" {
  count                        = var.grafana_enabled ? 1 : 0
  security_group_id            = aws_security_group.grafana_endpoint[0].id
  referenced_security_group_id = var.vpn_security_group_id
  description                  = "HTTPS from the VPN"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_endpoint" "grafana" {
  count               = var.grafana_enabled ? 1 : 0
  vpc_id              = var.vpc_id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.grafana-workspace"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = var.access_subnet_ids
  security_group_ids  = [aws_security_group.grafana_endpoint[0].id]
  tags                = { Name = "${var.name}-grafana" }
}

data "aws_iam_policy_document" "grafana_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["grafana.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "grafana" {
  statement {
    sid = "ReadMetricsLogsTraces"
    actions = [
      "aps:ListWorkspaces",
      "cloudwatch:DescribeAlarms", "cloudwatch:DescribeAlarmsForMetric",
      "cloudwatch:GetMetricData", "cloudwatch:ListMetrics",
      "ec2:DescribeRegions", "tag:GetResources",
      "xray:BatchGetTraces", "xray:GetGroups", "xray:GetServiceGraph",
      "xray:GetTraceGraph", "xray:GetTraceSummaries", "xray:GetTimeSeriesServiceStatistics",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ReadPrometheus"
    actions   = ["aps:DescribeWorkspace", "aps:GetLabels", "aps:GetMetricMetadata", "aps:GetSeries", "aps:QueryMetrics"]
    resources = [aws_prometheus_workspace.this.arn]
  }
}

resource "aws_iam_role" "grafana" {
  name               = "${var.name}-grafana"
  assume_role_policy = data.aws_iam_policy_document.grafana_assume.json
}

resource "aws_iam_role_policy" "grafana" {
  name   = "read"
  role   = aws_iam_role.grafana.id
  policy = data.aws_iam_policy_document.grafana.json
}

resource "aws_security_group" "grafana" {
  name        = "${var.name}-grafana"
  description = "Queries of Grafana to ClickHouse and Kafka"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-grafana" }
}

resource "aws_vpc_security_group_egress_rule" "grafana" {
  security_group_id = aws_security_group.grafana.id
  description       = "Inside the network"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 9098
}

# All queries of Grafana leave through this network, also those to metrics and logs of AWS.
resource "aws_vpc_security_group_egress_rule" "grafana_aws" {
  count             = var.grafana_uses_nat ? 1 : 0
  security_group_id = aws_security_group.grafana.id
  description       = "AWS without a private endpoint; names are recorded by the DNS firewall"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_grafana_workspace" "this" {
  count                    = var.grafana_enabled ? 1 : 0
  name                     = var.name
  account_access_type      = "CURRENT_ACCOUNT"
  authentication_providers = ["AWS_SSO"]
  permission_type          = "CUSTOMER_MANAGED"
  role_arn                 = aws_iam_role.grafana.arn
  data_sources             = ["PROMETHEUS", "CLOUDWATCH", "XRAY"]
  configuration = jsonencode({
    plugins         = { pluginAdminEnabled = true }
    unifiedAlerting = { enabled = false }
  })

  network_access_control {
    prefix_list_ids = []
    vpce_ids        = [aws_vpc_endpoint.grafana[0].id]
  }
  vpc_configuration {
    subnet_ids         = var.app_subnet_ids
    security_group_ids = [aws_security_group.grafana.id]
  }
}

resource "aws_grafana_role_association" "this" {
  for_each     = var.grafana_enabled ? { for role, groups in var.grafana_groups : role => groups if length(groups) > 0 } : {}
  workspace_id = aws_grafana_workspace.this[0].id
  role         = each.key
  group_ids    = each.value
}
