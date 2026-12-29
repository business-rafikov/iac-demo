# Catalog exports for all cells. Contains products and suppliers' stock, never personal data.
module "catalog_exchange" {
  source           = "../../modules/s3-bucket"
  name             = "${var.common.project}-catalog-exchange-${var.common.account_ids[var.account]}"
  expiration_days  = 30
  policy_documents = [data.aws_iam_policy_document.catalog_exchange.json]
}

data "aws_iam_policy_document" "catalog_exchange" {
  statement {
    sid       = "EveryCellReads"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.common.project}-catalog-exchange-${var.common.account_ids[var.account]}/*"]
    principals {
      type        = "AWS"
      identifiers = [for cell in values(var.cells) : "arn:aws:iam::${var.common.account_ids[cell.account]}:root"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/${var.common.project}-*-crm-jobs-task"]
    }
  }
  statement {
    sid       = "CatalogOwnerWrites"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${var.common.project}-catalog-exchange-${var.common.account_ids[var.account]}/*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[var.cells[local.catalog_owner].account]}:root"]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/${var.common.project}-${local.catalog_owner}-crm-jobs-task"]
    }
  }
}
