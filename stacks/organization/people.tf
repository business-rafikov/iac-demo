# People: groups, permission sets and the accounts where they apply. IAM Identity Center is
# switched on once by hand (README, "Setup"); everything else is described here.
data "aws_ssoadmin_instances" "this" {}

locals {
  instance_arn = one(data.aws_ssoadmin_instances.this.arns)
  store_id     = one(data.aws_ssoadmin_instances.this.identity_store_ids)

  groups = {
    operations   = "Operates all environments, incident response"
    developers   = "Development team, Dubai and Bengaluru"
    data-science = "Reads events and logs through the VPN"
    support-l2   = "L2 support, Philippines and Brazil: CRM only, no rights in AWS"
    emergency    = "On-call persons who may enter servers and containers"
    break-glass  = "Two owners, for the case that the VPN or the normal login fails"
    billing      = "Reads costs"
  }

  permission_sets = {
    developer = {
      text    = "Full work in development, except rights of people", hours = 8
      managed = ["PowerUserAccess"], inline = null
    }
    viewer = {
      text    = "Structure and metrics, no customer data", hours = 8
      managed = ["job-function/ViewOnlyAccess", "CloudWatchReadOnlyAccess", "AWSXrayReadOnlyAccess"]
      inline  = data.aws_iam_policy_document.no_customer_data.json
    }
    operator = {
      text    = "Reads everything except customer data and secrets", hours = 8
      managed = ["ReadOnlyAccess", "AWSSupportAccess"]
      inline  = data.aws_iam_policy_document.no_customer_data.json
    }
    data-reader = {
      text    = "Reads Kafka topics and the ClickHouse login", hours = 8
      managed = [], inline = data.aws_iam_policy_document.data_reader.json
    }
    emergency = {
      text    = "Enters servers, containers and the toolbox, only through the VPN", hours = 1
      managed = ["ReadOnlyAccess"], inline = data.aws_iam_policy_document.emergency.json
    }
    dashboards = {
      text    = "Applies the stack grafana from a computer on the VPN", hours = 2
      managed = [], inline = data.aws_iam_policy_document.dashboards.json
    }
    chaos = {
      text    = "Runs chaos experiments: chaos/", hours = 8
      managed = ["ReadOnlyAccess"], inline = data.aws_iam_policy_document.chaos.json
    }
    break-glass = {
      text    = "Administrator, every use is an incident", hours = 1
      managed = ["AdministratorAccess"], inline = null
    }
    billing = {
      text    = "Costs", hours = 4
      managed = ["job-function/Billing"], inline = null
    }
  }

  workloads = [for name, account in var.accounts : name if account.unit != "foundation"]
  all       = keys(var.accounts)

  # Who may do what, and where.
  assignments = concat(
    [for account in ["development"] : { group = "developers", set = "developer", account = account }],
    [for account in local.workloads : { group = "developers", set = "viewer", account = account } if account != "development"],
    [for account in local.all : { group = "operations", set = "operator", account = account }],
    [for account in local.workloads : { group = "data-science", set = "data-reader", account = account }],
    [for account in local.workloads : { group = "operations", set = "dashboards", account = account }],
    [for account in var.chaos_accounts : { group = "operations", set = "chaos", account = account }],
    [for account in local.workloads : { group = "emergency", set = "emergency", account = account }],
    [for account in local.all : { group = "break-glass", set = "break-glass", account = account }],
    [for account in local.all : { group = "billing", set = "billing", account = account }],
  )
}

resource "aws_identitystore_group" "this" {
  for_each          = local.groups
  identity_store_id = local.store_id
  display_name      = "${var.common.project}-${each.key}"
  description       = each.value
}

data "aws_iam_policy_document" "no_customer_data" {
  statement {
    sid    = "NoCustomerDataAndSecrets"
    effect = "Deny"
    actions = [
      "secretsmanager:GetSecretValue", "s3:GetObject*", "logs:GetLogEvents", "logs:FilterLogEvents", "logs:StartQuery", "logs:GetLogRecord",
      "logs:StartLiveTail", "kafka-cluster:*", "rds:Download*", "ssm:StartSession", "ecs:ExecuteCommand",
      "bedrock:Invoke*", "sqs:ReceiveMessage", "athena:GetQueryResults*",
      "dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:Query", "dynamodb:Scan", "dynamodb:PartiQL*", "dynamodb:GetRecords",
    ]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "data_reader" {
  statement {
    sid       = "ReadEvents"
    actions   = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster", "kafka-cluster:DescribeTopic", "kafka-cluster:ReadData"]
    resources = ["arn:aws:kafka:*:*:cluster/${var.common.project}-*", "arn:aws:kafka:*:*:topic/${var.common.project}-*"]
  }
  statement {
    sid       = "OwnConsumerGroups"
    actions   = ["kafka-cluster:AlterGroup", "kafka-cluster:DescribeGroup"]
    resources = ["arn:aws:kafka:*:*:group/${var.common.project}-*/*/data-science-*"]
  }
  statement {
    sid       = "FindCluster"
    actions   = ["kafka:ListClusters*", "kafka:DescribeCluster*", "kafka:GetBootstrapBrokers"]
    resources = ["*"]
  }
  statement {
    sid       = "ClickHouseLogin"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:*:*:secret:${var.common.project}-*/clickhouse/datascience-*"]
  }
  statement {
    sid       = "ClickHouseLoginKey"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["secretsmanager.*.amazonaws.com"]
    }
  }
  statement {
    sid       = "OnlyThroughVpn"
    effect    = "Deny"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["*"]
    condition {
      test     = "Null"
      variable = "aws:SourceVpc"
      values   = ["true"]
    }
  }
}

data "aws_iam_policy_document" "dashboards" {
  statement {
    sid       = "OwnStateOnly"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${var.common.project}-tfstate-*/grafana.tfstate*"]
  }
  statement {
    sid       = "FindState"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.common.project}-tfstate-*"]
  }
  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["s3.*.amazonaws.com"]
    }
  }
  statement {
    sid = "ShortLivedGrafanaToken"
    actions = [
      "grafana:DescribeWorkspace", "grafana:ListWorkspaces", "grafana:CreateWorkspaceServiceAccount", "grafana:DeleteWorkspaceServiceAccount",
      "grafana:ListWorkspaceServiceAccounts", "grafana:CreateWorkspaceServiceAccountToken", "grafana:DeleteWorkspaceServiceAccountToken",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "FindMetrics"
    actions   = ["aps:ListWorkspaces", "aps:DescribeWorkspace", "aps:ListTagsForResource"]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "emergency" {
  statement {
    sid       = "EnterServers"
    actions   = ["ssm:StartSession"]
    resources = ["arn:aws:ec2:*:*:instance/*", "arn:aws:ssm:*:*:document/SSM-SessionManagerRunShell"]
  }
  statement {
    sid       = "EndOwnSessions"
    actions   = ["ssm:TerminateSession", "ssm:ResumeSession"]
    resources = ["arn:aws:ssm:*:*:session/$${aws:username}-*", "arn:aws:ssm:*:*:session/$${aws:userid}*"]
  }
  statement {
    sid       = "EnterContainers"
    actions   = ["ecs:ExecuteCommand"]
    resources = ["arn:aws:ecs:*:*:cluster/${var.common.project}-*", "arn:aws:ecs:*:*:task/${var.common.project}-*/*"]
  }
  statement {
    sid       = "StartToolboxAndMigrations"
    actions   = ["ecs:RunTask"]
    resources = ["arn:aws:ecs:*:*:task-definition/${var.common.project}-*-toolbox:*", "arn:aws:ecs:*:*:task-definition/${var.common.project}-*-migrate-*:*"]
  }
  statement {
    sid       = "StopTasksAndRepeatDeliveries"
    actions   = ["ecs:StopTask", "ecs:UpdateService", "ecs:StopServiceDeployment"]
    resources = ["arn:aws:ecs:*:*:*/${var.common.project}-*"]
  }
  statement {
    sid       = "RolesOfTasks"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::*:role/${var.common.project}-*-tasks-execution", "arn:aws:iam::*:role/${var.common.project}-*-toolbox"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
  statement {
    sid       = "DatabaseLogins"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:*:*:secret:${var.common.project}-*", "arn:aws:secretsmanager:*:*:secret:rds!db-*"]
  }
  statement {
    sid       = "SessionKeys"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = ["*"]
  }
  # Requests from the VPN reach AWS through private endpoints and carry the network ID. Where an
  # environment has no private endpoint for a service, its data stays closed for this right.
  statement {
    sid    = "OnlyThroughVpn"
    effect = "Deny"
    actions = [
      "ssm:StartSession", "ecs:ExecuteCommand", "ecs:RunTask", "secretsmanager:GetSecretValue",
      "s3:GetObject*", "logs:GetLogEvents", "logs:FilterLogEvents", "logs:StartQuery", "logs:StartLiveTail", "logs:GetLogRecord",
      "rds:Download*", "sqs:ReceiveMessage", "athena:GetQueryResults*", "bedrock:Invoke*",
      "dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:Query", "dynamodb:Scan", "dynamodb:PartiQL*", "dynamodb:GetRecords",
    ]
    resources = ["*"]
    condition {
      test     = "Null"
      variable = "aws:SourceVpc"
      values   = ["true"]
    }
  }
}

# Exactly the changes that chaos/ makes; scripts/test_chaos.py compares both.
data "aws_iam_policy_document" "chaos" {
  source_policy_documents = [data.aws_iam_policy_document.no_customer_data.json]
  statement {
    sid       = "ServicesOfCells"
    actions   = ["ecs:StopTask", "ecs:UpdateService"]
    resources = ["arn:aws:ecs:*:*:task/${var.common.project}-*/*", "arn:aws:ecs:*:*:service/${var.common.project}-*/*"]
  }
  statement {
    sid       = "StartToolbox"
    actions   = ["ecs:RunTask"]
    resources = ["arn:aws:ecs:*:*:task-definition/${var.common.project}-*-toolbox:*"]
  }
  # AWS does not limit these actions to single resources.
  statement {
    sid = "WithoutResource"
    actions = [
      "ecs:RegisterTaskDefinition", "ecs:DeregisterTaskDefinition", "application-autoscaling:RegisterScalableTarget",
      "ec2:CreateNetworkAcl", "ec2:ReplaceNetworkAclAssociation", "guardduty:CreateSampleFindings",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "RolesOfContainers"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::*:role/${var.common.project}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
  statement {
    sid       = "RestartDataStores"
    actions   = ["rds:RebootDBInstance", "elasticache:TestFailover", "elasticache:RebootCacheCluster", "kafka:RebootBroker"]
    resources = ["arn:aws:rds:*:*:db:${var.common.project}-*", "arn:aws:elasticache:*:*:*:${var.common.project}-*", "arn:aws:kafka:*:*:cluster/${var.common.project}-*"]
  }
  statement {
    sid       = "RestoreIntoCopy"
    actions   = ["rds:RestoreDBInstanceToPointInTime"]
    resources = ["arn:aws:rds:*:*:db:${var.common.project}-*", "arn:aws:rds:*:*:subgrp:${var.common.project}-*", "arn:aws:rds:*:*:pg:*", "arn:aws:rds:*:*:og:*"]
  }
  statement {
    sid       = "OnlyTheCopy"
    actions   = ["rds:DeleteDBInstance", "rds:AddTagsToResource"]
    resources = ["arn:aws:rds:*:*:db:${var.common.project}-*-chaos"]
  }
  statement {
    sid       = "ClickHouseServers"
    actions   = ["ec2:StopInstances", "ec2:StartInstances"]
    resources = ["arn:aws:ec2:*:*:instance/*"]
    condition {
      test     = "StringLike"
      variable = "aws:ResourceTag/Name"
      values   = ["${var.common.project}-*-clickhouse-*"]
    }
  }
  statement {
    sid       = "NameOwnNetworkAcl"
    actions   = ["ec2:CreateTags"]
    resources = ["arn:aws:ec2:*:*:network-acl/*"]
    condition {
      test     = "StringEquals"
      variable = "ec2:CreateAction"
      values   = ["CreateNetworkAcl"]
    }
  }
  statement {
    sid       = "DeleteOwnNetworkAcl"
    actions   = ["ec2:DeleteNetworkAcl"]
    resources = ["arn:aws:ec2:*:*:network-acl/*"]
    condition {
      test     = "StringLike"
      variable = "aws:ResourceTag/Name"
      values   = ["${var.common.project}-*-chaos"]
    }
  }
  # Encrypted disks and copies of databases need a grant for the service that uses them.
  statement {
    sid       = "KeysThroughServices"
    actions   = ["kms:CreateGrant", "kms:DescribeKey", "kms:Decrypt", "kms:GenerateDataKeyWithoutPlaintext"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["ec2.*.amazonaws.com", "rds.*.amazonaws.com"]
    }
  }
  statement {
    sid       = "RaiseAlarms"
    actions   = ["cloudwatch:SetAlarmState"]
    resources = ["arn:aws:cloudwatch:*:*:alarm:${var.common.project}-*"]
  }
  statement {
    sid       = "NotesForTheRollback"
    actions   = ["ssm:PutParameter", "ssm:DeleteParameter"]
    resources = ["arn:aws:ssm:*:*:parameter/${var.common.project}-*/chaos"]
  }
}

resource "aws_ssoadmin_permission_set" "this" {
  for_each         = local.permission_sets
  instance_arn     = local.instance_arn
  name             = "${var.common.project}-${each.key}"
  description      = each.value.text
  session_duration = "PT${each.value.hours}H"
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each = merge([
    for name, set in local.permission_sets : { for policy in set.managed : "${name}-${policy}" => { set = name, policy = policy } }
  ]...)
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.set].arn
  managed_policy_arn = "arn:aws:iam::aws:policy/${each.value.policy}"
}

resource "aws_ssoadmin_permission_set_inline_policy" "this" {
  for_each           = toset(["viewer", "operator", "data-reader", "dashboards", "emergency", "chaos"])
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  inline_policy      = local.permission_sets[each.key].inline
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each           = { for item in local.assignments : "${item.group}-${item.set}-${item.account}" => item }
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.set].arn
  principal_type     = "GROUP"
  principal_id       = aws_identitystore_group.this[each.value.group].group_id
  target_type        = "AWS_ACCOUNT"
  target_id          = aws_organizations_account.this[each.value.account].id
}
