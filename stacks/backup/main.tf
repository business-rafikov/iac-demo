# Second account for backups. The accounts that create backups can add copies but never
# delete them; after the lock is final, neither can anybody here.
data "aws_iam_policy_document" "key" {
  for_each = var.vaults
  statement {
    sid       = "Administration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[var.account]}:root"]
    }
  }
}

resource "aws_kms_key" "this" {
  for_each                = var.vaults
  region                  = each.value.region
  description             = "Backups of ${each.key}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.key[each.key].json
}

resource "aws_backup_vault" "this" {
  for_each    = var.vaults
  region      = each.value.region
  name        = "${var.common.project}-${each.key}"
  kms_key_arn = aws_kms_key.this[each.key].arn
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_backup_vault_lock_configuration" "this" {
  for_each            = var.vaults
  region              = each.value.region
  backup_vault_name   = aws_backup_vault.this[each.key].name
  min_retention_days  = 7
  max_retention_days  = 400
  changeable_for_days = 7
}

data "aws_iam_policy_document" "vault" {
  for_each = var.vaults
  statement {
    sid       = "CopyFromTheCell"
    actions   = ["backup:CopyIntoBackupVault"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.common.account_ids[each.value.source_account]}:root"]
    }
  }
}

resource "aws_backup_vault_policy" "this" {
  for_each          = var.vaults
  region            = each.value.region
  backup_vault_name = aws_backup_vault.this[each.key].name
  policy            = data.aws_iam_policy_document.vault[each.key].json
}
