# Records of actions and configuration changes. Nobody can change or delete them for a year.
locals {
  buckets = {
    trail  = "${var.common.project}-trail-${var.common.account_ids[var.account]}"
    config = "${var.common.project}-config-${var.common.account_ids[var.account]}"
  }
}

data "aws_iam_policy_document" "writers" {
  for_each = { trail = "cloudtrail.amazonaws.com", config = "config.amazonaws.com" }

  statement {
    sid       = "CheckRights"
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.buckets[each.key]}"]
    principals {
      type        = "Service"
      identifiers = [each.value]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceOrgID"
      values   = [var.common.organization_id]
    }
  }
  statement {
    sid       = "WriteRecords"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.buckets[each.key]}/AWSLogs/*"]
    principals {
      type        = "Service"
      identifiers = [each.value]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceOrgID"
      values   = [var.common.organization_id]
    }
  }
}

# AWS Config writes with the service-linked role of each account.
data "aws_iam_policy_document" "config_roles" {
  statement {
    sid       = "ConfigRoles"
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.buckets["config"]}"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [var.common.organization_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/aws-service-role/config.amazonaws.com/*"]
    }
  }
  statement {
    sid       = "ConfigRolesWrite"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.buckets["config"]}/AWSLogs/*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [var.common.organization_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/aws-service-role/config.amazonaws.com/*"]
    }
  }
}

module "bucket" {
  source           = "../../modules/s3-bucket"
  for_each         = local.buckets
  name             = each.value
  object_lock_days = 365
  expiration_days  = 730
  policy_documents = concat(
    [data.aws_iam_policy_document.writers[each.key].json],
    each.key == "config" ? [data.aws_iam_policy_document.config_roles.json] : [],
  )
}
