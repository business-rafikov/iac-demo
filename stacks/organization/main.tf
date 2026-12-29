# Accounts and rules that nobody in a member account can switch off.
resource "aws_organizations_organization" "this" {
  feature_set          = "ALL"
  enabled_policy_types = ["SERVICE_CONTROL_POLICY", "BACKUP_POLICY"]
  aws_service_access_principals = [
    "access-analyzer.amazonaws.com", "backup.amazonaws.com", "cloudtrail.amazonaws.com", "config.amazonaws.com",
    "guardduty.amazonaws.com", "malware-protection.guardduty.amazonaws.com", "securityhub.amazonaws.com", "sso.amazonaws.com",
  ]
  lifecycle {
    prevent_destroy = true
  }
}

# Without this permission copies of backups into the backup account fail. The other two are the
# defaults of AWS: Terraform would report them as differences if they were missing here.
resource "aws_backup_global_settings" "this" {
  global_settings = {
    isCrossAccountBackupEnabled     = "true"
    isMpaEnabled                    = "false"
    isDelegatedAdministratorEnabled = "false"
  }
  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_organizational_unit" "this" {
  for_each  = toset(["foundation", "development", "production"])
  name      = each.key
  parent_id = aws_organizations_organization.this.roots[0].id
}

resource "aws_organizations_account" "this" {
  for_each                   = var.accounts
  name                       = "${var.common.project}-${each.key}"
  email                      = coalesce(each.value.email, format(var.contacts.aws_accounts, each.key))
  parent_id                  = aws_organizations_organizational_unit.this[each.value.unit].id
  iam_user_access_to_billing = "DENY"
  role_name                  = "OrganizationAccountAccessRole"
  close_on_deletion          = false
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [role_name, iam_user_access_to_billing]
  }
}

# --- What nobody may do ------------------------------------------------------

data "aws_iam_policy_document" "everywhere" {
  statement {
    sid    = "KeepRecordingAndDetection"
    effect = "Deny"
    actions = [
      "cloudtrail:DeleteTrail", "cloudtrail:StopLogging", "cloudtrail:UpdateTrail",
      "config:DeleteConfigurationRecorder", "config:DeleteDeliveryChannel", "config:StopConfigurationRecorder",
      "guardduty:DeleteDetector", "guardduty:DisassociateFromAdministratorAccount",
      "securityhub:DisableSecurityHub", "securityhub:DisassociateFromAdministratorAccount",
      "organizations:LeaveOrganization", "account:CloseAccount",
    ]
    resources = ["*"]
  }
  # Terraform sets how often GuardDuty reports, only in the account security.
  statement {
    sid       = "KeepAttackDetection"
    effect    = "Deny"
    actions   = ["guardduty:UpdateDetector"]
    resources = ["*"]

    condition {
      test     = "ArnNotLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/${var.common.project}-security-pipeline-apply"]
    }
  }

  statement {
    sid       = "NoRoot"
    effect    = "Deny"
    actions   = ["*"]
    resources = ["*"]
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:root"]
    }
  }
  statement {
    sid       = "NoPermanentKeys"
    effect    = "Deny"
    actions   = ["iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile"]
    resources = ["*"]
  }
  statement {
    sid       = "StorageStaysPrivate"
    effect    = "Deny"
    actions   = ["s3:PutAccountPublicAccessBlock", "ec2:DisableSnapshotBlockPublicAccess", "ec2:DisableEbsEncryptionByDefault"]
    resources = ["*"]
    condition {
      test     = "ArnNotLike"
      variable = "aws:PrincipalArn"
      # break-glass runs the stack account for the first time, before a pipeline exists.
      values = [
        "arn:aws:iam::*:role/${var.common.project}-*-pipeline-apply",
        "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${local.break_glass}_*",
      ]
    }
  }
}

# Place of storage: each account works only in its regions. Services without a region and the
# AI models (their area is limited by the roles of the services) are excepted, and so is the
# identity service: Grafana asks it for its groups in the only region where it exists.
data "aws_iam_policy_document" "regions" {
  for_each = { for name, account in var.accounts : name => account if account.unit != "foundation" }
  statement {
    sid    = "OnlyPermittedRegions"
    effect = "Deny"
    not_actions = [
      "access-analyzer:*", "account:*", "acm:*", "bedrock:Invoke*", "budgets:*", "ce:*", "cloudfront:*", "cloudwatch:*",
      "globalaccelerator:*", "health:*", "iam:*", "kms:*", "logs:*", "organizations:*", "route53:*", "route53domains:*",
      "s3:ListAllMyBuckets", "serverlessrepo:*", "shield:*", "sns:*", "sso:*", "sso-directory:*", "sts:*", "support:*", "tag:*", "trustedadvisor:*", "wafv2:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestedRegion"
      values   = var.common.regions[each.key]
    }
    # Exchange of catalog and reports: these buckets are in the main region of the shared account.
    condition {
      test     = "StringNotEquals"
      variable = "aws:ResourceAccount"
      values   = [aws_organizations_account.this["shared"].id]
    }
  }
}

# Development and testing cannot start large servers.
data "aws_iam_policy_document" "small" {
  statement {
    sid       = "OnlySmallServers"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = ["arn:aws:ec2:*:*:instance/*"]
    condition {
      test     = "ForAnyValue:StringNotLike"
      variable = "ec2:InstanceType"
      values   = ["*.nano", "*.micro", "*.small", "*.medium", "*.large"]
    }
  }
  statement {
    sid       = "OnlySmallDatabases"
    effect    = "Deny"
    actions   = ["rds:CreateDBInstance", "rds:ModifyDBInstance"]
    resources = ["arn:aws:rds:*:*:db:*"]
    condition {
      test     = "ForAnyValue:StringNotLike"
      variable = "rds:DatabaseClass"
      values   = ["db.t4g.*", "db.m7g.large"]
    }
  }
}

resource "aws_organizations_policy" "everywhere" {
  name    = "${var.common.project}-everywhere"
  type    = "SERVICE_CONTROL_POLICY"
  content = data.aws_iam_policy_document.everywhere.minified_json
}

resource "aws_organizations_policy_attachment" "everywhere" {
  for_each  = aws_organizations_organizational_unit.this
  policy_id = aws_organizations_policy.everywhere.id
  target_id = each.value.id
}

resource "aws_organizations_policy" "regions" {
  for_each = data.aws_iam_policy_document.regions
  name     = "${var.common.project}-regions-${each.key}"
  type     = "SERVICE_CONTROL_POLICY"
  content  = each.value.minified_json
}

resource "aws_organizations_policy_attachment" "regions" {
  for_each  = aws_organizations_policy.regions
  policy_id = each.value.id
  target_id = aws_organizations_account.this[each.key].id
}

resource "aws_organizations_policy" "small" {
  name    = "${var.common.project}-small-sizes"
  type    = "SERVICE_CONTROL_POLICY"
  content = data.aws_iam_policy_document.small.minified_json
}

resource "aws_organizations_policy_attachment" "small" {
  policy_id = aws_organizations_policy.small.id
  target_id = aws_organizations_organizational_unit.this["development"].id
}

# --- Record of all actions in all accounts and regions -----------------------

resource "aws_cloudtrail" "this" {
  count                         = var.archive_ready ? 1 : 0
  name                          = "${var.common.project}-organization"
  s3_bucket_name                = "${var.common.project}-trail-${aws_organizations_account.this["log-archive"].id}"
  is_organization_trail         = true
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  depends_on                    = [aws_organizations_organization.this]
}

# --- Security account manages detection for everybody ------------------------

resource "aws_guardduty_organization_admin_account" "this" {
  for_each         = toset(distinct(flatten(values(var.common.regions))))
  region           = each.key
  admin_account_id = aws_organizations_account.this["security"].id
  depends_on       = [aws_organizations_account.this]
}

resource "aws_securityhub_organization_admin_account" "this" {
  for_each         = toset(distinct(flatten(values(var.common.regions))))
  region           = each.key
  admin_account_id = aws_organizations_account.this["security"].id
  depends_on       = [aws_organizations_account.this]
}

resource "aws_organizations_delegated_administrator" "access_analyzer" {
  account_id        = aws_organizations_account.this["security"].id
  service_principal = "access-analyzer.amazonaws.com"
  depends_on        = [aws_organizations_account.this]
}

# --- Every login with break-glass raises an alarm ----------------------------
# IAM Identity Center reports logins only here. The account security passes them on to people.

locals {
  security_bus = "arn:aws:events:${var.region}:${var.common.account_ids["security"]}:event-bus/default"
  break_glass  = "${var.common.project}-break-glass"
}

resource "aws_cloudwatch_event_rule" "break_glass" {
  count       = var.archive_ready ? 1 : 0
  name        = "${var.common.project}-break-glass"
  description = "Somebody logged in with break-glass"
  # Reading events, to which GetRoleCredentials belongs, arrive only with this state.
  state = "ENABLED_WITH_ALL_CLOUDTRAIL_MANAGEMENT_EVENTS"
  event_pattern = jsonencode({
    source = ["aws.sso"]
    detail = {
      eventSource = ["sso.amazonaws.com"]
      eventName   = ["Federate", "GetRoleCredentials"]
      "$or" = [
        { serviceEventDetails = { role_name = [local.break_glass] } },
        { requestParameters = { roleName = [local.break_glass] } },
      ]
    }
  })
}

data "aws_iam_policy_document" "break_glass_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.common.account_ids[var.account]]
    }
  }
}

data "aws_iam_policy_document" "break_glass" {
  statement {
    actions   = ["events:PutEvents"]
    resources = [local.security_bus]
  }
}

resource "aws_iam_role" "break_glass" {
  count              = var.archive_ready ? 1 : 0
  name               = "${var.common.project}-forward-break-glass"
  assume_role_policy = data.aws_iam_policy_document.break_glass_assume.json
}

resource "aws_iam_role_policy" "break_glass" {
  count  = var.archive_ready ? 1 : 0
  name   = "forward"
  role   = aws_iam_role.break_glass[0].id
  policy = data.aws_iam_policy_document.break_glass.json
}

resource "aws_cloudwatch_event_target" "break_glass" {
  count    = var.archive_ready ? 1 : 0
  rule     = aws_cloudwatch_event_rule.break_glass[0].name
  arn      = local.security_bus
  role_arn = aws_iam_role.break_glass[0].arn
}
