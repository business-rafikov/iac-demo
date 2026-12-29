# Protection against overuse. Level 1 (hard limits) is in the organization rules and in the
# highest numbers of scaling; level 2 (usage alarms) here and in the cells; level 3 (unusual
# costs) and level 4 (monthly limit) here.
locals {
  # AWS knows only its own currency: from here on all amounts are converted.
  budget_kind    = var.environment == "production" ? "production" : "other"
  has_workload   = contains(["development", "testing", "production"], var.environment)
  cost_alerts    = var.budgets.alerts[local.budget_kind]
  stop_at_limit  = contains(var.budgets.stop_at_limit, var.account)
  monthly_budget = var.budgets.monthly[var.account]
  unit_value     = var.money.unit.amount * var.money.aws.rate
  monthly_limit  = local.monthly_budget * local.unit_value
  service_limits = { for service, units in var.budgets.services[local.budget_kind] : service => units * local.unit_value if local.has_workload }
  unusual_amount = max(1, floor(max(local.cost_alerts.unusual_minimum, local.monthly_budget / 100) * local.unit_value))
}

module "alarm_key" {
  source             = "../../modules/kms"
  name               = "${local.prefix}-cost-alarms"
  description        = "Cost and quota alarms"
  service_principals = ["budgets.amazonaws.com", "costalerts.amazonaws.com", "cloudwatch.amazonaws.com", "events.amazonaws.com"]
}

resource "aws_sns_topic" "cost" {
  name              = "${local.prefix}-cost"
  display_name      = "${upper(var.account)} cost alarm" # sender of the e-mails
  kms_master_key_id = module.alarm_key.arn
}

data "aws_iam_policy_document" "cost" {
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.cost.arn]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com", "costalerts.amazonaws.com", "cloudwatch.amazonaws.com", "events.amazonaws.com"]
    }
    condition {
      test     = "StringEqualsIfExists"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "cost" {
  arn    = aws_sns_topic.cost.arn
  policy = data.aws_iam_policy_document.cost.json
}

resource "aws_sns_topic_subscription" "cost" {
  for_each  = toset(local.receivers.cost)
  topic_arn = aws_sns_topic.cost.arn
  protocol  = startswith(each.key, "https://") ? "https" : "email"
  endpoint  = each.key
}

# --- Level 4: monthly and daily limit ----------------------------------------

resource "aws_budgets_budget" "month" {
  name         = "${local.prefix}-month"
  budget_type  = "COST"
  limit_amount = format("%.2f", local.monthly_limit)
  limit_unit   = var.money.aws.currency
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = concat(
      [for percent in local.cost_alerts.month_percent : { percent = percent, type = "ACTUAL" }],
      [for percent in local.cost_alerts.forecast_percent : { percent = percent, type = "FORECASTED" }],
    )
    content {
      comparison_operator       = "GREATER_THAN"
      threshold                 = notification.value.percent
      threshold_type            = "PERCENTAGE"
      notification_type         = notification.value.type
      subscriber_sns_topic_arns = [aws_sns_topic.cost.arn]
    }
  }
}

# Follows real costs: AWS sets the amount to the average of the last months. It is an
# addition to the fixed limit, because an average also gets used to slowly growing waste.
resource "aws_budgets_budget" "usual_month" {
  count       = local.cost_alerts.adaptive == null ? 0 : 1
  name        = "${local.prefix}-usual-month"
  budget_type = "COST"
  time_unit   = "MONTHLY"
  auto_adjust_data {
    auto_adjust_type = "HISTORICAL"
    historical_options {
      budget_adjustment_period = local.cost_alerts.adaptive.months
    }
  }
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = local.cost_alerts.adaptive.month_percent
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost.arn]
  }
}

# One expensive day, compared with the monthly limit or, when adaptive, with recent days.
resource "aws_budgets_budget" "day" {
  name         = "${local.prefix}-day"
  budget_type  = "COST"
  limit_amount = local.cost_alerts.adaptive == null ? format("%.2f", local.monthly_limit / 30) : null
  limit_unit   = local.cost_alerts.adaptive == null ? var.money.aws.currency : null
  time_unit    = "DAILY"
  dynamic "auto_adjust_data" {
    for_each = local.cost_alerts.adaptive == null ? [] : [local.cost_alerts.adaptive]
    content {
      auto_adjust_type = "HISTORICAL"
      historical_options {
        budget_adjustment_period = auto_adjust_data.value.days
      }
    }
  }
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = local.cost_alerts.day_percent
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost.arn]
  }
}

# Expensive services have limits of their own.
resource "aws_budgets_budget" "service" {
  for_each     = local.service_limits
  name         = "${local.prefix}-${replace(lower(each.key), " ", "-")}"
  budget_type  = "COST"
  limit_amount = format("%.2f", each.value)
  limit_unit   = var.money.aws.currency
  time_unit    = "MONTHLY"
  cost_filter {
    name   = "Service"
    values = [each.key]
  }
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost.arn]
  }
}

# Outside production nothing new can be created once the monthly limit is used. Production
# is never stopped automatically.
data "aws_iam_policy_document" "stop" {
  statement {
    sid    = "NoNewResources"
    effect = "Deny"
    actions = [
      "ec2:RunInstances", "ec2:CreateNatGateway", "rds:CreateDBInstance", "ecs:CreateService", "ecs:RunTask",
      "kafka:CreateCluster*", "elasticache:CreateReplicationGroup", "bedrock:Invoke*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "stop" {
  count  = local.stop_at_limit ? 1 : 0
  name   = "${local.prefix}-budget-reached"
  policy = data.aws_iam_policy_document.stop.json
}

data "aws_iam_policy_document" "budget_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "budget" {
  count              = local.stop_at_limit ? 1 : 0
  name               = "${local.prefix}-budget-action"
  assume_role_policy = data.aws_iam_policy_document.budget_assume.json
}

data "aws_iam_policy_document" "budget" {
  count = local.stop_at_limit ? 1 : 0
  statement {
    actions   = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
    resources = [aws_iam_role.pipeline["apply"].arn]
    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values   = [aws_iam_policy.stop[0].arn]
    }
  }
}

resource "aws_iam_role_policy" "budget" {
  count  = local.stop_at_limit ? 1 : 0
  name   = "attach"
  role   = aws_iam_role.budget[0].id
  policy = data.aws_iam_policy_document.budget[0].json
}

resource "aws_budgets_budget_action" "stop" {
  count              = local.stop_at_limit ? 1 : 0
  budget_name        = aws_budgets_budget.month.name
  action_type        = "APPLY_IAM_POLICY"
  approval_model     = "AUTOMATIC"
  notification_type  = "ACTUAL"
  execution_role_arn = aws_iam_role.budget[0].arn
  action_threshold {
    action_threshold_type  = "PERCENTAGE"
    action_threshold_value = 100
  }
  definition {
    iam_action_definition {
      policy_arn = aws_iam_policy.stop[0].arn
      roles      = [aws_iam_role.pipeline["apply"].name]
    }
  }
  subscriber {
    subscription_type = "SNS"
    address           = aws_sns_topic.cost.arn
  }
}

# --- Level 3: unusual costs --------------------------------------------------

resource "aws_ce_anomaly_monitor" "this" {
  name              = local.prefix
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

resource "aws_ce_anomaly_subscription" "this" {
  name             = local.prefix
  frequency        = "IMMEDIATE"
  monitor_arn_list = [aws_ce_anomaly_monitor.this.arn]
  subscriber {
    type    = "SNS"
    address = aws_sns_topic.cost.arn
  }
  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = [tostring(local.unusual_amount)]
    }
  }
}

# --- Level 2: used share of quotas -------------------------------------------

locals {
  quotas = {
    fargate-vcpu = { service = "Fargate", resource = "vCPU", type = "Resource", class = "Standard/OnDemand", metric = "ResourceCount" }
    ec2-vcpu     = { service = "EC2", resource = "vCPU", type = "Resource", class = "Standard/OnDemand", metric = "ResourceCount" }
  }
}

resource "aws_cloudwatch_metric_alarm" "quota" {
  for_each            = local.has_workload ? local.quotas : {}
  alarm_name          = "${local.prefix}-quota-${each.key}"
  alarm_description   = "80 % of a quota used. Runbook: claude/runbooks.md#overuse"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.cost.arn]
  metric_query {
    id          = "share"
    expression  = "(usage / SERVICE_QUOTA(usage)) * 100"
    label       = "Used share of the quota"
    return_data = true
  }
  metric_query {
    id = "usage"
    metric {
      namespace   = "AWS/Usage"
      metric_name = each.value.metric
      period      = 300
      stat        = "Maximum"
      dimensions = {
        Service  = each.value.service
        Resource = each.value.resource
        Type     = each.value.type
        Class    = each.value.class
      }
    }
  }
}
