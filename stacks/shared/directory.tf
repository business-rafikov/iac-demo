# Customer directory: in which location a customer is at home. An entry is a number (UUID) or the
# keyed hash of an e-mail address, the name of the location and a time. Nothing else can be
# written. AWS copies the table to every location, so each one can ask it when others fail.
locals {
  # Also closed cells: a copy without requests costs almost nothing.
  public_cells      = { for name, cell in var.cells : name => cell if length(cell.countries) > 0 }
  directory_name    = "${var.common.project}-customer-directory"
  directory_regions = { for name, cell in local.public_cells : name => var.common.regions[cell.account][0] }
  directory_copies  = toset([for region in distinct(values(local.directory_regions)) : region if region != var.region])
  directory_keys    = merge({ (var.region) = aws_kms_key.directory.arn }, { for region, key in aws_kms_replica_key.directory : region => key.arn })
}

resource "aws_kms_key" "directory" {
  description             = "Customer directory"
  multi_region            = true
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_kms_replica_key" "directory" {
  for_each                = local.directory_copies
  region                  = each.key
  description             = "Customer directory"
  primary_key_arn         = aws_kms_key.directory.arn
  deletion_window_in_days = 30
}

resource "aws_dynamodb_table" "directory" {
  name                        = local.directory_name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "id"
  deletion_protection_enabled = true
  # Copies need the stream.
  stream_enabled   = true
  stream_view_type = "NEW_AND_OLD_IMAGES"

  attribute {
    name = "id"
    type = "S"
  }
  on_demand_throughput {
    max_read_request_units  = var.directory_limits.reads_per_second
    max_write_request_units = var.directory_limits.writes_per_second
  }
  point_in_time_recovery {
    enabled = true
  }
  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.directory.arn
  }
  dynamic "replica" {
    for_each = local.directory_copies
    content {
      region_name                 = replica.key
      kms_key_arn                 = aws_kms_replica_key.directory[replica.key].arn
      point_in_time_recovery      = true
      deletion_protection_enabled = true
    }
  }
  lifecycle {
    prevent_destroy = true
  }
}

# Each location uses the copy in its own region, through a role that only its CRM can take.
data "aws_iam_policy_document" "directory_assume" {
  for_each = local.public_cells
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[each.value.account]}:root"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:PrincipalArn"
      values = [for service in ["crm-api", "crm-web", "crm-worker"] :
        "arn:aws:iam::${var.common.account_ids[each.value.account]}:role/${var.common.project}-${each.key}-${service}-task"
      ]
    }
  }
}

data "aws_iam_policy_document" "directory" {
  for_each = local.public_cells
  # No Scan and no Query: nobody can list customers.
  statement {
    sid       = "AskAndRemove"
    actions   = ["dynamodb:GetItem", "dynamodb:DeleteItem"]
    resources = ["arn:aws:dynamodb:${local.directory_regions[each.key]}:${var.common.account_ids[var.account]}:table/${local.directory_name}"]
  }
  statement {
    sid       = "WriteOnlyTheLocation"
    actions   = ["dynamodb:PutItem"]
    resources = ["arn:aws:dynamodb:${local.directory_regions[each.key]}:${var.common.account_ids[var.account]}:table/${local.directory_name}"]
    condition {
      test     = "ForAllValues:StringEquals"
      variable = "dynamodb:Attributes"
      values   = ["id", "location", "changed_at"]
    }
    condition {
      test     = "Null"
      variable = "dynamodb:Attributes"
      values   = ["false"]
    }
  }
  statement {
    sid       = "KeyOfTheDirectory"
    actions   = ["kms:Decrypt", "kms:DescribeKey", "kms:Encrypt", "kms:GenerateDataKey*", "kms:ReEncrypt*"]
    resources = [local.directory_keys[local.directory_regions[each.key]]]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["dynamodb.${local.directory_regions[each.key]}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "directory" {
  for_each           = local.public_cells
  name               = "${var.common.project}-directory-${each.key}"
  description        = "Customer directory for the CRM of ${each.key}"
  assume_role_policy = data.aws_iam_policy_document.directory_assume[each.key].json
}

resource "aws_iam_role_policy" "directory" {
  for_each = local.public_cells
  name     = "directory"
  role     = aws_iam_role.directory[each.key].id
  policy   = data.aws_iam_policy_document.directory[each.key].json
}
