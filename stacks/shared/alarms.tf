# Alarms on what all locations have in common: the entry that sends visitors to their location,
# the signatures of the public names, and the customer directory. AWS raises an alarm only in
# the region of its metric, therefore each region has a topic.
locals {
  prefix        = "${var.common.project}-${var.account}"
  alarm_regions = toset(var.common.regions[var.account])
  # All of them concern customers in production.
  channels = toset(concat(
    var.contacts.telegram == null ? [] : ["telegram"],
    var.contacts.on_call == null ? [] : ["on-call"],
  ))
}

data "aws_iam_policy_document" "alarm_key" {
  statement {
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[var.account]}:root"]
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

resource "aws_kms_key" "alarms" {
  for_each                = local.alarm_regions
  region                  = each.key
  description             = "${local.prefix} alarms"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.alarm_key.json
}

resource "aws_sns_topic" "critical" {
  for_each          = local.alarm_regions
  region            = each.key
  name              = "${local.prefix}-critical"
  display_name      = "${upper(var.account)} critical alarm" # sender of the e-mails
  kms_master_key_id = aws_kms_key.alarms[each.key].arn
}

data "aws_iam_policy_document" "critical" {
  for_each = local.alarm_regions
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.critical[each.key].arn]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEqualsIfExists"
      variable = "aws:SourceAccount"
      values   = [var.common.account_ids[var.account]]
    }
  }
}

resource "aws_sns_topic_policy" "critical" {
  for_each = local.alarm_regions
  region   = each.key
  arn      = aws_sns_topic.critical[each.key].arn
  policy   = data.aws_iam_policy_document.critical[each.key].json
}

resource "aws_sns_topic_subscription" "critical" {
  for_each = merge([for region in local.alarm_regions : {
    for target in local.receivers.critical : "${region}-${target}" => { region = region, target = target }
  }]...)
  region    = each.value.region
  topic_arn = aws_sns_topic.critical[each.value.region].arn
  protocol  = startswith(each.value.target, "https://") ? "https" : "email"
  endpoint  = each.value.target
}

module "channel_key" {
  source                = "../../modules/kms"
  name                  = "${local.prefix}-alarm-channels"
  description           = "Tokens and logs of alarm channels"
  allow_cloudwatch_logs = true
}

module "alarm_channel" {
  source   = "../../modules/alarm-channel"
  for_each = local.channels

  name    = local.prefix
  channel = each.key
  label   = upper(var.account)
  topics = merge(
    { for region, topic in aws_sns_topic.critical : region => { arn = topic.arn, region = region, level = "critical", label = null } },
    # Differences between AWS and the code wake nobody.
    { for name in ["drift"] : name => { arn = aws_sns_topic.drift.arn, region = var.region, level = "warning", label = "ALL ACCOUNTS" } if each.key == "telegram" },
  )
  chat_id             = try(var.contacts.telegram.chats.production, "")
  service_url         = try(var.contacts.on_call.url, "")
  repository_url      = "https://github.com/${var.common.github.owner}/${var.common.github.repository}"
  failure_topic_arn   = aws_sns_topic.critical[var.region].arn
  secrets_kms_key_arn = module.channel_key.arn
  logs_kms_key_arn    = module.channel_key.arn
  log_retention_days  = 365
}

# --- Entry and names: AWS reports them only in us-east-1 ---------------------

# An unusable signature makes all names of the domain unreachable for many customers.
resource "aws_cloudwatch_metric_alarm" "dnssec" {
  for_each            = { failure = "DNSSECInternalFailure", key = "DNSSECKeySigningKeysNeedingAction" }
  region              = "us-east-1"
  alarm_name          = "${local.prefix}-dnssec-${each.key}"
  alarm_description   = "Public names cannot be signed. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/Route53"
  metric_name         = each.value
  dimensions          = { HostedZoneId = aws_route53_zone.this.zone_id }
  statistic           = "Sum"
  period              = 14400 # AWS measures every four hours
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.critical["us-east-1"].arn]
  ok_actions          = [aws_sns_topic.critical["us-east-1"].arn]
}

resource "aws_cloudwatch_metric_alarm" "router_function" {
  region              = "us-east-1"
  alarm_name          = "${local.prefix}-router-function-errors"
  alarm_description   = "Visitors are not sent to their location. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/CloudFront"
  metric_name         = "FunctionExecutionErrors"
  dimensions          = { FunctionName = aws_cloudfront_function.router.name, Region = "Global" }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.critical["us-east-1"].arn]
  ok_actions          = [aws_sns_topic.critical["us-east-1"].arn]
}

# View from outside. The redirect itself counts as healthy.
resource "aws_route53_health_check" "router" {
  type              = "HTTPS"
  fqdn              = var.common.domain
  resource_path     = "/"
  port              = 443
  request_interval  = 30
  failure_threshold = 3
  regions           = ["us-east-1", "eu-west-1", "ap-southeast-2"]
  tags              = { Name = "${local.prefix}-router" }
}

resource "aws_cloudwatch_metric_alarm" "router_health" {
  region              = "us-east-1"
  alarm_name          = "${local.prefix}-router-unreachable"
  alarm_description   = "The common address is not reachable from outside. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  dimensions          = { HealthCheckId = aws_route53_health_check.router.id }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.critical["us-east-1"].arn]
  ok_actions          = [aws_sns_topic.critical["us-east-1"].arn]
}

# --- Customer directory: its upper limit is reached --------------------------

resource "aws_cloudwatch_metric_alarm" "directory" {
  for_each = merge([for region in distinct(values(local.directory_regions)) : {
    for kind in ["Read", "Write"] : "${region}-${lower(kind)}" => { region = region, metric = "${kind}ThrottleEvents" }
  }]...)
  region              = each.value.region
  alarm_name          = "${local.prefix}-directory-${each.key}-refused"
  alarm_description   = "The customer directory refuses requests above its limit. Runbook: claude/runbooks.md#other-locations"
  namespace           = "AWS/DynamoDB"
  metric_name         = each.value.metric
  dimensions          = { TableName = aws_dynamodb_table.directory.name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.critical[each.value.region].arn]
  ok_actions          = [aws_sns_topic.critical[each.value.region].arn]
}
