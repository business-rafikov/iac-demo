# First stack in every account: state storage, login of the pipeline, safe defaults and all
# levels of protection against overuse, before any other resource exists.
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  prefix     = "${var.common.project}-${var.account}"
}

# --- State -------------------------------------------------------------------

module "state_key" {
  source      = "../../modules/kms"
  name        = "${local.prefix}-state"
  description = "Terraform state of ${var.account}"
}

module "state" {
  source          = "../../modules/s3-bucket"
  name            = "${var.common.project}-tfstate-${local.account_id}"
  kms_key_arn     = module.state_key.arn
  noncurrent_days = 365
}

# --- Login of GitHub Actions without stored keys -----------------------------

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  # Names and unchangeable numbers: a foreign repository that later gets the same name is refused.
  github_subject = "repo:${var.common.github.owner}@${var.common.github.owner_id}/${var.common.github.repository}@${var.common.github.repository_id}"

  # Two locks for each role: the subject (this repository, branch main or the GitHub
  # environment of this account) and the workflow file as it stands on main.
  pipeline_roles = merge({
    plan  = { subject = "${local.github_subject}:ref:refs/heads/main", workflows = ["plan.yml", "drift.yml"] }
    apply = { subject = "${local.github_subject}:environment:${var.account}", workflows = ["apply.yml"] }
    task  = { subject = "${local.github_subject}:environment:${var.account}", workflows = ["migrate.yml"] }
    }, var.account == "shared" ? {
    release = { subject = "${local.github_subject}:ref:refs/heads/main", workflows = ["release.yml"] }
    report  = { subject = "${local.github_subject}:ref:refs/heads/main", workflows = ["drift.yml"] }
  } : {})
}

data "aws_iam_policy_document" "pipeline_assume" {
  for_each = local.pipeline_roles
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [each.value.subject]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:job_workflow_ref"
      values   = [for file in each.value.workflows : "${var.common.github.owner}/${var.common.github.repository}/.github/workflows/${file}@refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "pipeline" {
  for_each             = local.pipeline_roles
  name                 = "${local.prefix}-pipeline-${each.key}"
  description          = "GitHub Actions: ${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.pipeline_assume[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan" {
  role       = aws_iam_role.pipeline["plan"].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Reading for a plan does not include customer data or secret values. One exception: Terraform
# reads the token of the cache during each plan (modules/cache). It opens nothing outside the
# private network, which the pipeline cannot reach.
locals {
  cache_tokens = "arn:aws:secretsmanager:*:${local.account_id}:secret:${var.common.project}-*/cache-*"
}

data "aws_iam_policy_document" "plan" {
  statement {
    sid    = "NoCustomerData"
    effect = "Deny"
    actions = [
      "secretsmanager:GetSecretValue", "ssm:GetParameter*", "logs:GetLogEvents", "logs:FilterLogEvents",
      "logs:StartQuery", "logs:StartLiveTail", "kafka-cluster:*", "rds-db:connect", "rds:Download*", "athena:*", "sqs:ReceiveMessage",
      "dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:Query", "dynamodb:Scan", "dynamodb:PartiQL*", "dynamodb:GetRecords",
    ]
    not_resources = ["arn:aws:ssm:*::parameter/aws/service/*", local.cache_tokens]
  }
  statement {
    sid       = "CacheToken"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [local.cache_tokens]
  }
  statement {
    sid       = "CacheTokenKey"
    actions   = ["kms:Decrypt"]
    resources = ["arn:aws:kms:*:${local.account_id}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:SecretARN"
      values   = [local.cache_tokens]
    }
  }
  # Names of a cell are in the account shared; a plan only looks at them.
  statement {
    sid       = "ReadPublicNames"
    actions   = ["sts:AssumeRole"]
    resources = ["arn:aws:iam::${var.common.account_ids["shared"]}:role/${var.common.project}-dns-*-read"]
  }
  statement {
    sid           = "NoObjectsExceptState"
    effect        = "Deny"
    actions       = ["s3:GetObject*"]
    not_resources = ["${module.state.arn}/*"]
  }
  statement {
    sid       = "StateLock"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${module.state.arn}/*.tflock"]
  }
  # The plan is kept next to the state and not in GitHub, because it can contain settings.
  statement {
    sid       = "KeepPlans"
    actions   = ["s3:PutObject"]
    resources = ["${module.state.arn}/plans/*"]
  }
  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [module.state_key.arn]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "limits"
  role   = aws_iam_role.pipeline["plan"].id
  policy = data.aws_iam_policy_document.plan.json
}

# Applying creates roles and keys and therefore needs wide rights. They are limited by the
# rules of the organization, by the GitHub environment, and by the statements below.
resource "aws_iam_role_policy_attachment" "apply" {
  role       = aws_iam_role.pipeline["apply"].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

data "aws_iam_policy_document" "apply" {
  statement {
    sid    = "NoDirectAccessAndNoLongLivedKeys"
    effect = "Deny"
    actions = [
      "ssm:StartSession", "ecs:ExecuteCommand", "iam:CreateUser", "iam:CreateAccessKey",
      "iam:CreateLoginProfile", "backup:DeleteRecoveryPoint", "backup:DeleteBackupVault",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "apply" {
  name   = "limits"
  role   = aws_iam_role.pipeline["apply"].id
  policy = data.aws_iam_policy_document.apply.json
}

# Database migrations: start one of the prepared tasks and wait for it, nothing else.
data "aws_iam_policy_document" "task" {
  statement {
    actions   = ["ecs:RunTask"]
    resources = ["arn:aws:ecs:${var.region}:${local.account_id}:task-definition/${var.common.project}-*-migrate-*:*"]
  }
  statement {
    actions   = ["ecs:DescribeTasks"]
    resources = ["arn:aws:ecs:${var.region}:${local.account_id}:task/${var.common.project}-*/*"]
  }
  statement {
    actions   = ["ec2:DescribeSubnets", "ec2:DescribeSecurityGroups"]
    resources = ["*"]
  }
  statement {
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/${var.common.project}-*-tasks-execution"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "task" {
  name   = "migrations"
  role   = aws_iam_role.pipeline["task"].id
  policy = data.aws_iam_policy_document.task.json
}

# Releases: see whether an image exists and what its scan found, nothing else.
data "aws_iam_policy_document" "release" {
  statement {
    actions   = ["ecr:DescribeImages", "ecr:DescribeImageScanFindings"]
    resources = ["arn:aws:ecr:${var.region}:${local.account_id}:repository/${var.common.project}/*"]
  }
}

resource "aws_iam_role_policy" "release" {
  count  = contains(keys(local.pipeline_roles), "release") ? 1 : 0
  name   = "images"
  role   = aws_iam_role.pipeline["release"].id
  policy = data.aws_iam_policy_document.release.json
}

# Nightly comparison: send one alarm (stacks/shared/drift.tf), nothing else.
data "aws_iam_policy_document" "report" {
  statement {
    actions   = ["sns:Publish"]
    resources = ["arn:aws:sns:${var.region}:${local.account_id}:${local.prefix}-drift"]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = ["arn:aws:kms:${var.region}:${local.account_id}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["sns.${var.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "report" {
  count  = contains(keys(local.pipeline_roles), "report") ? 1 : 0
  name   = "alarm"
  role   = aws_iam_role.pipeline["report"].id
  policy = data.aws_iam_policy_document.report.json
}

# --- Safe defaults in every used region --------------------------------------

resource "aws_s3_account_public_access_block" "this" {
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_ebs_encryption_by_default" "this" {
  for_each = toset(var.common.regions[var.account])
  region   = each.key
  enabled  = true
}

resource "aws_ec2_instance_metadata_defaults" "this" {
  for_each                    = toset(var.common.regions[var.account])
  region                      = each.key
  http_tokens                 = "required"
  http_put_response_hop_limit = 1
}

resource "aws_ebs_snapshot_block_public_access" "this" {
  for_each = toset(var.common.regions[var.account])
  region   = each.key
  state    = "block-all-sharing"
}

# --- Record of every change of configuration ---------------------------------

locals {
  recorded_regions = var.archive_ready ? toset(var.common.regions[var.account]) : toset([])
}

resource "aws_iam_service_linked_role" "config" {
  aws_service_name = "config.amazonaws.com"
}

resource "aws_config_configuration_recorder" "this" {
  for_each = local.recorded_regions
  region   = each.key
  name     = "default"
  role_arn = aws_iam_service_linked_role.config.arn
  recording_group {
    all_supported                 = true
    include_global_resource_types = each.key == var.region
  }
  recording_mode {
    recording_frequency = var.environment == "production" ? "CONTINUOUS" : "DAILY"
  }
}

resource "aws_config_delivery_channel" "this" {
  for_each       = local.recorded_regions
  region         = each.key
  name           = "default"
  s3_bucket_name = "${var.common.project}-config-${var.common.account_ids["log-archive"]}"
  depends_on     = [aws_config_configuration_recorder.this]
}

resource "aws_config_configuration_recorder_status" "this" {
  for_each   = local.recorded_regions
  region     = each.key
  name       = aws_config_configuration_recorder.this[each.key].name
  is_enabled = true
  depends_on = [aws_config_delivery_channel.this]
}
