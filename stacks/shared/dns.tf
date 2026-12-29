# Public DNS with DNSSEC. Cells change only their own names, through a role per cell.
resource "aws_route53_zone" "this" {
  name    = var.common.domain
  comment = "Public names of the ecommerce system"
  lifecycle {
    prevent_destroy = true
  }
}

data "aws_iam_policy_document" "dnssec_key" {
  statement {
    sid       = "Administration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[var.account]}:root"]
    }
  }
  statement {
    sid       = "SignZone"
    actions   = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["dnssec-route53.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.common.account_ids[var.account]]
    }
  }
  statement {
    sid       = "SignZoneGrant"
    actions   = ["kms:CreateGrant"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["dnssec-route53.amazonaws.com"]
    }
    condition {
      test     = "Bool"
      variable = "kms:GrantIsForAWSResource"
      values   = ["true"]
    }
  }
}

resource "aws_kms_key" "dnssec" {
  region                   = "us-east-1"
  description              = "DNSSEC of ${var.common.domain}"
  customer_master_key_spec = "ECC_NIST_P256"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30
  policy                   = data.aws_iam_policy_document.dnssec_key.json
}

resource "aws_route53_key_signing_key" "this" {
  hosted_zone_id             = aws_route53_zone.this.id
  key_management_service_arn = aws_kms_key.dnssec.arn
  name                       = "main"
}

resource "aws_route53_hosted_zone_dnssec" "this" {
  hosted_zone_id = aws_route53_key_signing_key.this.hosted_zone_id
}

# Only Amazon may issue certificates for these names.
resource "aws_route53_record" "caa" {
  zone_id = aws_route53_zone.this.zone_id
  name    = var.common.domain
  type    = "CAA"
  ttl     = 3600
  records = ["0 issue \"amazon.com\"", "0 issuewild \"amazon.com\"", "0 iodef \"mailto:${var.contacts.addresses["security"]}\""]
}

# The domain sends no e-mail until a mail service is chosen; nobody can pretend otherwise.
resource "aws_route53_record" "mail" {
  for_each = var.sends_mail ? {} : {
    (var.common.domain)                 = "v=spf1 -all"
    "_dmarc.${var.common.domain}"       = "v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s"
    "*._domainkey.${var.common.domain}" = "v=DKIM1; p="
  }
  zone_id = aws_route53_zone.this.zone_id
  name    = each.key
  type    = "TXT"
  ttl     = 3600
  records = [each.value]
}

# Two roles for each cell: "change" for applying, "read" for calculating a plan. Neither
# reaches the names of another cell.
locals {
  dns_roles = merge([
    for name, cell in var.cells : {
      (name)         = { cell = name, account = cell.account, pipeline = "apply", change = true }
      "${name}-read" = { cell = name, account = cell.account, pipeline = "plan", change = false }
    }
  ]...)
}

data "aws_iam_policy_document" "dns_assume" {
  for_each = local.dns_roles
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[each.value.account]}:root"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values = [
        "arn:aws:iam::${var.common.account_ids[each.value.account]}:role/${var.common.project}-${each.value.account}-pipeline-${each.value.pipeline}",
        "arn:aws:iam::${var.common.account_ids[each.value.account]}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${var.common.project}-break-glass_*",
      ]
    }
  }
}

data "aws_iam_policy_document" "dns" {
  for_each = local.dns_roles
  statement {
    sid       = "ReadZone"
    actions   = ["route53:GetHostedZone", "route53:ListResourceRecordSets", "route53:ListTagsForResource"]
    resources = [aws_route53_zone.this.arn]
  }
  statement {
    sid       = "FindZone"
    actions   = ["route53:GetChange", "route53:ListHostedZones", "route53:ListHostedZonesByName"]
    resources = ["*"]
  }
  dynamic "statement" {
    for_each = each.value.change ? [1] : []
    content {
      sid       = "OwnNamesOnly"
      actions   = ["route53:ChangeResourceRecordSets"]
      resources = [aws_route53_zone.this.arn]
      condition {
        test     = "ForAllValues:StringLike"
        variable = "route53:ChangeResourceRecordSetsNormalizedRecordNames"
        values   = ["${each.value.cell}.${var.common.domain}", "*.${each.value.cell}.${var.common.domain}"]
      }
      condition {
        test     = "Null"
        variable = "route53:ChangeResourceRecordSetsNormalizedRecordNames"
        values   = ["false"]
      }
    }
  }
}

resource "aws_iam_role" "dns" {
  for_each           = local.dns_roles
  name               = "${var.common.project}-dns-${each.key}"
  description        = "Names of the cell ${each.value.cell}: ${each.value.change ? "change" : "read"}"
  assume_role_policy = data.aws_iam_policy_document.dns_assume[each.key].json
}

resource "aws_iam_role_policy" "dns" {
  for_each = local.dns_roles
  name     = "own-names"
  role     = aws_iam_role.dns[each.key].id
  policy   = data.aws_iam_policy_document.dns[each.key].json
}
