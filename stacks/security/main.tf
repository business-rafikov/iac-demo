# Detection covers every region that any account uses.
locals {
  regions = sort(distinct(flatten(values(var.common.regions))))
}

# Detection of attacks and weak settings for all accounts.
resource "aws_guardduty_detector" "this" {
  for_each                     = toset(local.regions)
  region                       = each.key
  enable                       = true
  finding_publishing_frequency = "FIFTEEN_MINUTES"
}

resource "aws_guardduty_organization_configuration" "this" {
  for_each                         = aws_guardduty_detector.this
  region                           = each.key
  detector_id                      = each.value.id
  auto_enable_organization_members = "ALL"
}

resource "aws_guardduty_organization_configuration_feature" "this" {
  for_each = {
    for pair in setproduct(local.regions, ["S3_DATA_EVENTS", "RDS_LOGIN_EVENTS", "EBS_MALWARE_PROTECTION", "RUNTIME_MONITORING"]) :
    "${pair[0]}-${pair[1]}" => { region = pair[0], feature = pair[1] }
  }
  region      = each.value.region
  detector_id = aws_guardduty_detector.this[each.value.region].id
  name        = each.value.feature
  auto_enable = "ALL"

  dynamic "additional_configuration" {
    for_each = each.value.feature == "RUNTIME_MONITORING" ? ["ECS_FARGATE_AGENT_MANAGEMENT", "EC2_AGENT_MANAGEMENT"] : []
    content {
      name        = additional_configuration.value
      auto_enable = "ALL"
    }
  }
  depends_on = [aws_guardduty_organization_configuration.this]
}

resource "aws_securityhub_account" "this" {
  for_each                 = toset(local.regions)
  region                   = each.key
  enable_default_standards = true
}

resource "aws_securityhub_organization_configuration" "this" {
  for_each              = aws_securityhub_account.this
  region                = each.key
  auto_enable           = true
  auto_enable_standards = "DEFAULT"
}

resource "aws_securityhub_finding_aggregator" "this" {
  linking_mode      = "SPECIFIED_REGIONS"
  specified_regions = [for region in local.regions : region if region != var.region]
  depends_on        = [aws_securityhub_account.this]
}

# Finds resources that are reachable from outside the organization.
resource "aws_accessanalyzer_analyzer" "this" {
  for_each      = toset(local.regions)
  region        = each.key
  analyzer_name = "${var.common.project}-external-access"
  type          = "ORGANIZATION"
}

# --- Alarms ------------------------------------------------------------------

module "key" {
  source                = "../../modules/kms"
  name                  = "${var.common.project}-security-alarms"
  description           = "Security alarms"
  service_principals    = ["events.amazonaws.com", "cloudwatch.amazonaws.com"]
  allow_cloudwatch_logs = true
}

resource "aws_sns_topic" "this" {
  name              = "${var.common.project}-security"
  display_name      = "ALL ACCOUNTS security alarm" # sender of the e-mails
  kms_master_key_id = module.key.arn
}

data "aws_iam_policy_document" "topic" {
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.this.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEqualsIfExists"
      variable = "aws:SourceAccount"
      values   = [var.common.account_ids[var.account]]
    }
  }
}

resource "aws_sns_topic_policy" "this" {
  arn    = aws_sns_topic.this.arn
  policy = data.aws_iam_policy_document.topic.json
}

resource "aws_sns_topic_subscription" "this" {
  for_each  = toset(local.receivers.security)
  topic_arn = aws_sns_topic.this.arn
  protocol  = startswith(each.key, "https://") ? "https" : "email"
  endpoint  = each.key
}

# Security Hub brings the findings of all regions and services to this region.
resource "aws_cloudwatch_event_rule" "findings" {
  name        = "${var.common.project}-serious-findings"
  description = "New findings of high and critical severity"
  event_pattern = jsonencode({
    source      = ["aws.securityhub"]
    detail-type = ["Security Hub Findings - Imported"]
    detail = {
      findings = {
        Severity    = { Label = ["HIGH", "CRITICAL"] }
        Workflow    = { Status = ["NEW"] }
        RecordState = ["ACTIVE"]
        Compliance  = { Status = [{ "anything-but" = ["PASSED"] }] }
      }
    }
  })
}

resource "aws_cloudwatch_event_target" "findings" {
  rule = aws_cloudwatch_event_rule.findings.name
  arn  = aws_sns_topic.this.arn
}

# GuardDuty findings have no compliance status and are passed on directly.
resource "aws_cloudwatch_event_rule" "guardduty" {
  for_each      = toset(local.regions)
  region        = each.key
  name          = "${var.common.project}-guardduty"
  description   = "Suspicion of an attack"
  event_pattern = jsonencode({ source = ["aws.guardduty"], detail-type = ["GuardDuty Finding"], detail = { severity = [{ numeric = [">=", 7] }] } })
}

data "aws_iam_policy_document" "events_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "events" {
  statement {
    actions   = ["events:PutEvents"]
    resources = ["arn:aws:events:${var.region}:${var.common.account_ids[var.account]}:event-bus/default"]
  }
}

resource "aws_iam_role" "events" {
  name               = "${var.common.project}-forward-findings"
  assume_role_policy = data.aws_iam_policy_document.events_assume.json
}

resource "aws_iam_role_policy" "events" {
  name   = "forward"
  role   = aws_iam_role.events.id
  policy = data.aws_iam_policy_document.events.json
}

# In the main region to the topic, from other regions to the main region.
resource "aws_cloudwatch_event_target" "guardduty" {
  for_each = aws_cloudwatch_event_rule.guardduty
  region   = each.key
  rule     = each.value.name
  arn      = each.key == var.region ? aws_sns_topic.this.arn : "arn:aws:events:${var.region}:${var.common.account_ids[var.account]}:event-bus/default"
  role_arn = each.key == var.region ? null : aws_iam_role.events.arn
}

# Logins with break-glass, reported by the management account (stacks/organization/main.tf).
data "aws_iam_policy_document" "bus" {
  statement {
    sid       = "LoginsWithBreakGlass"
    actions   = ["events:PutEvents"]
    resources = ["arn:aws:events:${var.region}:${var.common.account_ids[var.account]}:event-bus/default"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids["management"]}:root"]
    }
  }
}

resource "aws_cloudwatch_event_bus_policy" "this" {
  policy = data.aws_iam_policy_document.bus.json
}

resource "aws_cloudwatch_event_rule" "break_glass" {
  name          = "${var.common.project}-break-glass"
  description   = "Somebody logged in with break-glass"
  state         = "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS"
  event_pattern = jsonencode({ account = [var.common.account_ids["management"]], source = ["aws.sso"] })
}

resource "aws_cloudwatch_event_target" "break_glass" {
  rule = aws_cloudwatch_event_rule.break_glass.name
  arn  = aws_sns_topic.this.arn
}
