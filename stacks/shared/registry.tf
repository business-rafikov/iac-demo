# Images: one registry for all environments, copied to the regions of the cells. The tested
# image goes unchanged from development to production.
locals {
  cell_regions = distinct([for cell in values(var.cells) : var.common.regions[cell.account][0]])
  pushers = merge(var.pushers, {
    infrastructure = {
      repository    = var.common.github.repository
      repository_id = var.common.github.repository_id
      images        = var.infrastructure_images
    }
  })
  repositories = toset(flatten([for pusher in values(local.pushers) : pusher.images]))
}

# Old images are removed, in every region.
locals {
  image_cleanup = jsonencode({
    rules = [
      {
        rulePriority = 1, description = "Images without tag for 14 days"
        selection    = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 14 }
        action       = { type = "expire" }
      },
      {
        rulePriority = 2, description = "The newest 200 images"
        selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 200 }
        action       = { type = "expire" }
      },
    ]
  })
}

data "aws_iam_policy_document" "pull" {
  statement {
    sid     = "PullWithinOrganization"
    actions = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalOrgID"
      values   = [var.common.organization_id]
    }
  }
}

resource "aws_ecr_repository" "this" {
  for_each             = local.repositories
  name                 = "${var.common.project}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "KMS"
  }
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_ecr_repository_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name
  policy     = data.aws_iam_policy_document.pull.json
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name
  policy     = local.image_cleanup
}

resource "aws_ecr_replication_configuration" "this" {
  replication_configuration {
    rule {
      dynamic "destination" {
        for_each = toset([for region in local.cell_regions : region if region != var.region])
        content {
          region      = destination.value
          registry_id = var.common.account_ids[var.account]
        }
      }
      repository_filter {
        filter      = "${var.common.project}/"
        filter_type = "PREFIX_MATCH"
      }
    }
  }
}

# Copies in other regions get the same rights and rules.
resource "aws_ecr_repository_creation_template" "this" {
  for_each             = toset([for region in local.cell_regions : region if region != var.region])
  region               = each.key
  prefix               = var.common.project
  description          = "Copies of images"
  applied_for          = ["REPLICATION"]
  image_tag_mutability = "IMMUTABLE"
  repository_policy    = data.aws_iam_policy_document.pull.json
  lifecycle_policy     = local.image_cleanup
  encryption_configuration {
    encryption_type = "AES256"
  }
}

# --- Each application repository may push only its own image -----------------

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

data "aws_iam_policy_document" "push_assume" {
  for_each = local.pushers
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.common.github.owner}@${var.common.github.owner_id}/${each.value.repository}@${each.value.repository_id}:ref:refs/heads/main"]
    }
  }
}

data "aws_iam_policy_document" "push" {
  for_each = local.pushers
  statement {
    sid       = "Login"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "PushOwnImage"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload", "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [for image in each.value.images : aws_ecr_repository.this[image].arn]
  }
}

resource "aws_iam_role" "push" {
  for_each             = local.pushers
  name                 = "${var.common.project}-push-${each.key}"
  description          = "GitHub Actions of ${each.key}: push images"
  assume_role_policy   = data.aws_iam_policy_document.push_assume[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "push" {
  for_each = local.pushers
  name     = "push"
  role     = aws_iam_role.push[each.key].id
  policy   = data.aws_iam_policy_document.push[each.key].json
}
