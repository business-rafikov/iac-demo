# Daily backups with two further copies: another region of the same legal area, and a
# separate account whose vault nobody can empty. Restoring is tried every week.
data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = "${var.name}-backup"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy_attachment" "this" {
  for_each = toset([
    "service-role/AWSBackupServiceRolePolicyForBackup",
    "service-role/AWSBackupServiceRolePolicyForRestores",
    "AWSBackupServiceRolePolicyForS3Backup",
    "AWSBackupServiceRolePolicyForS3Restore",
  ])
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_backup_vault" "this" {
  name        = var.name
  kms_key_arn = var.kms_key_arn
}

resource "aws_backup_vault_lock_configuration" "this" {
  backup_vault_name   = aws_backup_vault.this.name
  min_retention_days  = 7
  max_retention_days  = 400
  changeable_for_days = 3
}

# Key and vault in the second region.
resource "aws_kms_key" "second_region" {
  region                  = var.second_region
  description             = "${var.name} backups"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_backup_vault" "second_region" {
  region      = var.second_region
  name        = var.name
  kms_key_arn = aws_kms_key.second_region.arn
}

resource "aws_backup_vault_lock_configuration" "second_region" {
  region              = var.second_region
  backup_vault_name   = aws_backup_vault.second_region.name
  min_retention_days  = 7
  max_retention_days  = 400
  changeable_for_days = 3
}

# A kind of data that is switched off here is left out of the plan without any message. AWS
# returns all kinds, not only these: later differences are therefore ignored.
resource "aws_backup_region_settings" "this" {
  resource_type_opt_in_preference = { RDS = true, EBS = true, S3 = true }
  lifecycle {
    ignore_changes = [resource_type_opt_in_preference]
  }
}

resource "aws_backup_plan" "this" {
  name = var.name

  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.this.name
    schedule          = "cron(0 ${var.hour_utc} * * ? *)"
    start_window      = 60
    completion_window = 360
    lifecycle {
      delete_after = 35
    }
    copy_action {
      destination_vault_arn = aws_backup_vault.second_region.arn
      lifecycle {
        delete_after = 35
      }
    }
    copy_action {
      destination_vault_arn = var.backup_account_vault_arn
      lifecycle {
        delete_after = 35
      }
    }
  }

  rule {
    rule_name         = "monthly"
    target_vault_name = aws_backup_vault.this.name
    schedule          = "cron(0 ${var.hour_utc + 2} 1 * ? *)"
    start_window      = 60
    completion_window = 360
    lifecycle {
      delete_after = 365
    }
    copy_action {
      destination_vault_arn = var.backup_account_vault_arn
      lifecycle {
        delete_after = 365
      }
    }
  }
}

resource "aws_backup_selection" "this" {
  name         = "tagged"
  plan_id      = aws_backup_plan.this.id
  iam_role_arn = aws_iam_role.this.arn
  selection_tag {
    type  = "STRINGEQUALS"
    key   = "Backup"
    value = "daily"
  }
}

# --- Restoring is tried, not assumed -----------------------------------------

resource "aws_backup_restore_testing_plan" "this" {
  name                         = replace(var.name, "-", "_")
  schedule_expression          = "cron(0 ${var.hour_utc + 4} ? * SUN *)"
  schedule_expression_timezone = "UTC"
  start_window_hours           = 2
  recovery_point_selection {
    algorithm             = "LATEST_WITHIN_WINDOW"
    include_vaults        = [aws_backup_vault.this.arn]
    recovery_point_types  = ["SNAPSHOT"]
    selection_window_days = 7
  }
}

resource "aws_backup_restore_testing_selection" "databases" {
  name                      = "databases"
  restore_testing_plan_name = aws_backup_restore_testing_plan.this.name
  protected_resource_type   = "RDS"
  protected_resource_arns   = var.database_arns
  iam_role_arn              = aws_iam_role.this.arn
  validation_window_hours   = 4
  restore_metadata_overrides = {
    dbSubnetGroupName = var.database_subnet_group
    multiAz           = "false"
  }
}

# --- Alarm on failures -------------------------------------------------------

resource "aws_cloudwatch_event_rule" "failed" {
  name        = "${var.name}-backup-failed"
  description = "A backup, copy or restore did not succeed"
  event_pattern = jsonencode({
    source      = ["aws.backup"]
    detail-type = ["Backup Job State Change", "Copy Job State Change", "Restore Job State Change"]
    detail = {
      "$or" = [
        { state = ["FAILED", "ABORTED", "EXPIRED"] },
        { status = ["FAILED", "ABORTED"] },
      ]
    }
  })
}

resource "aws_cloudwatch_event_target" "failed" {
  rule = aws_cloudwatch_event_rule.failed.name
  arn  = var.alarm_topic_arn
}

# No finished backup for more than a day is a failure too.
resource "aws_cloudwatch_metric_alarm" "missing" {
  alarm_name          = "${var.name}-backup-missing"
  alarm_description   = "No finished backup within a day. Runbook: claude/runbooks.md#backup"
  namespace           = "AWS/Backup"
  metric_name         = "NumberOfBackupJobsCompleted"
  dimensions          = { BackupVaultName = aws_backup_vault.this.name }
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
