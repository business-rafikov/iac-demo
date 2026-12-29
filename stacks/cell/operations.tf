# Monitoring, backups, feature flags, one-time tasks and emergency access.
module "observability" {
  source = "../../modules/observability"

  name                     = local.prefix
  label                    = upper(var.account)
  always_on                = var.office_hours == null
  subscriptions            = { for level in ["critical", "warning", "business"] : level => local.receivers[level] }
  vpc_id                   = module.network.vpc_id
  vpc_cidr                 = local.network_cidr
  access_subnet_ids        = module.network.subnet_ids["access"]
  app_subnet_ids           = module.network.subnet_ids["app"]
  vpn_security_group_id    = module.vpn.security_group_id
  grafana_enabled          = var.grafana_enabled
  grafana_uses_nat         = !var.network.all_private_endpoints
  database_identifiers     = { for name in keys(local.databases) : "${local.prefix}-${name}" => var.databases[name].storage_gb }
  replica_identifiers      = flatten([for name in sort(keys(local.databases)) : [for index in range(var.databases[name].replica_count) : "${local.prefix}-${name}-replica-${index}"]])
  database_max_connections = var.database_max_connections
  cache_nodes              = module.cache.member_clusters
  kafka_cluster_name       = module.kafka.cluster_name
  distribution_ids         = module.edge.distribution_ids
  cluster_name             = aws_ecs_cluster.this.name
  service_names            = sort(local.service_names)

  # A site that is not public cannot be checked from outside.
  health_checks = var.public_access ? {
    website = { host = local.public_hosts.website, path = "/healthz" }
    api     = { host = local.public_hosts.api, path = "/healthz" }
  } : {}
  ai_hourly_token_limits = { for key, model in local.ai_models : key => { model_id = model.id, limit = model.hourly_token_limit } }
  grafana_groups = {
    ADMIN  = [var.common.identity_groups["operations"]]
    EDITOR = [var.common.identity_groups["developers"]]
    VIEWER = [var.common.identity_groups["data-science"]]
  }

  alarms_kms_key_arn = module.key["alarms"].arn
  logs_kms_key_arn   = module.key["logs"].arn
  log_retention_days = var.log_retention_days
}

resource "aws_cloudwatch_metric_alarm" "nat_traffic" {
  for_each            = toset([for zone in range(var.network.nat_gateway_per_zone ? 3 : 1) : tostring(zone)])
  alarm_name          = "${local.prefix}-nat-${each.key}-unusual-traffic"
  alarm_description   = "Unusually much outgoing traffic: a loop or data theft. Runbook: claude/runbooks.md#overuse"
  comparison_operator = "GreaterThanUpperThreshold"
  evaluation_periods  = 2
  threshold_metric_id = "usual"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [local.topics["critical"]]
  ok_actions          = [local.topics["critical"]]
  metric_query {
    id          = "usual"
    expression  = "ANOMALY_DETECTION_BAND(bytes, 4)"
    label       = "Usual amount"
    return_data = true
  }
  metric_query {
    id          = "bytes"
    return_data = true
    metric {
      namespace   = "AWS/NATGateway"
      metric_name = "BytesOutToDestination"
      period      = 900
      stat        = "Sum"
      dimensions  = { NatGatewayId = module.network.nat_gateway_ids[each.key] }
    }
  }
}

module "feature_flags" {
  source      = "../../modules/feature-flags"
  name        = local.prefix
  environment = var.cell
  flags = {
    for name, flag in var.feature_flags : name => {
      description = flag.description
      owner       = flag.owner
      remove_by   = flag.remove_by
      enabled     = contains(keys(flag.environments), var.account)
      countries   = try(flag.environments[var.account].countries, [])
      percent     = try(flag.environments[var.account].percent, 0)
    }
  }
  rollout_minutes = var.environment == "production" ? 20 : 0
  # Server errors for customers take a change of flags back.
  rollback_alarm_arns = [aws_cloudwatch_metric_alarm.customer_errors.arn]
}

# All services behind the load balancer for customers together. It informs nobody, because the
# alarms of the single services do; feature flags return when it is raised.
resource "aws_cloudwatch_metric_alarm" "customer_errors" {
  alarm_name          = "${local.prefix}-customers-5xx"
  alarm_description   = "Server errors above 1 %: a change of feature flags returns. Runbook: claude/runbooks.md#service"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 1
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  metric_query {
    id          = "rate"
    expression  = "IF(requests > 50, 100 * errors / requests, 0)"
    label       = "Share of server errors"
    return_data = true
  }
  dynamic "metric_query" {
    for_each = { errors = "HTTPCode_Target_5XX_Count", requests = "RequestCount" }
    content {
      id = metric_query.key
      metric {
        namespace   = "AWS/ApplicationELB"
        metric_name = metric_query.value
        period      = 60
        stat        = "Sum"
        dimensions  = { LoadBalancer = aws_lb.this["edge"].arn_suffix }
      }
    }
  }
}

module "backup" {
  source = "../../modules/backup"
  count  = var.protected ? 1 : 0

  name                     = local.prefix
  second_region            = var.second_region
  backup_account_vault_arn = "arn:aws:backup:${var.region}:${local.backup_id}:backup-vault:${var.common.project}-${var.cell}"
  hour_utc                 = var.maintenance.backup_hour
  database_arns            = [for database in values(module.database) : database.arn]
  database_subnet_group    = module.database["crm"].subnet_group_name
  kms_key_arn              = module.key["data"].arn
  alarm_topic_arn          = local.topics["critical"]
}

# --- Databases outside production stop at night ------------------------------

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "database_hours" {
  statement {
    actions   = ["rds:StartDBInstance", "rds:StopDBInstance"]
    resources = [for database in values(module.database) : database.arn]
  }
}

resource "aws_iam_role" "database_hours" {
  count              = var.office_hours == null ? 0 : 1
  name               = "${local.prefix}-database-hours"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
}

resource "aws_iam_role_policy" "database_hours" {
  count  = var.office_hours == null ? 0 : 1
  name   = "start-stop"
  role   = aws_iam_role.database_hours[0].id
  policy = data.aws_iam_policy_document.database_hours.json
}

resource "aws_scheduler_schedule" "database_hours" {
  for_each = var.office_hours == null ? {} : merge([
    for name in keys(local.databases) : {
      "${name}-start" = { database = name, action = "startDBInstance", schedule = var.office_hours.start }
      "${name}-stop"  = { database = name, action = "stopDBInstance", schedule = var.office_hours.stop }
    }
  ]...)
  name                         = "${local.prefix}-db-${each.key}"
  schedule_expression          = each.value.schedule
  schedule_expression_timezone = var.office_hours.timezone
  flexible_time_window {
    mode = "OFF"
  }
  target {
    arn      = "arn:aws:scheduler:::aws-sdk:rds:${each.value.action}"
    role_arn = aws_iam_role.database_hours[0].arn
    input    = jsonencode({ DbInstanceIdentifier = module.database[each.value.database].identifier })
  }
}

# --- One-time tasks and emergency access -------------------------------------
# Tasks that are started by hand or by the pipeline, never run permanently:
#   db-bootstrap-<database>  creates database users once
#   migrate-<repository>     changes the schema before a release
#   toolbox                  shell with clients for all data stores, for emergencies

resource "aws_cloudwatch_log_group" "sessions" {
  name              = "/${local.prefix}/audit/sessions"
  retention_in_days = 400
  kms_key_id        = module.key["logs"].arn
}

# Recording of every session on servers.
resource "aws_ssm_document" "sessions" {
  name            = "SSM-SessionManagerRunShell"
  document_type   = "Session"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Recorded sessions of limited length"
    sessionType   = "Standard_Stream"
    inputs = {
      cloudWatchLogGroupName      = aws_cloudwatch_log_group.sessions.name
      cloudWatchEncryptionEnabled = true
      cloudWatchStreamingEnabled  = true
      s3BucketName                = ""
      s3KeyPrefix                 = ""
      s3EncryptionEnabled         = true
      idleSessionTimeout          = "15"
      maxSessionDuration          = "60"
      kmsKeyId                    = ""
      runAsEnabled                = false
      runAsDefaultUser            = ""
      shellProfile                = { linux = "", windows = "" }
    }
  })
}

resource "aws_security_group" "operations" {
  name        = "${local.prefix}-operations"
  description = "Migrations and emergency toolbox"
  vpc_id      = module.network.vpc_id
  tags        = { Name = "${local.prefix}-operations" }
}

resource "aws_vpc_security_group_egress_rule" "operations" {
  security_group_id = aws_security_group.operations.id
  description       = "Inside the network"
  cidr_ipv4         = local.network_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 65535
}

resource "aws_vpc_security_group_egress_rule" "operations_s3" {
  security_group_id = aws_security_group.operations.id
  description       = "S3 for image layers"
  prefix_list_id    = module.network.s3_prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Outside production some services of AWS have no private endpoint and are called through NAT.
resource "aws_vpc_security_group_egress_rule" "operations_aws" {
  count             = var.network.all_private_endpoints ? 0 : 1
  security_group_id = aws_security_group.operations.id
  description       = "AWS without a private endpoint; names are recorded by the DNS firewall"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_cloudwatch_log_group" "tasks" {
  name              = "/${local.prefix}/tasks"
  retention_in_days = 400
  kms_key_id        = module.key["logs"].arn
}

data "aws_iam_policy_document" "tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "tasks_execution" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [
      "arn:aws:ecr:${var.region}:${local.shared_id}:repository/*",
      "arn:aws:ecr:${var.region}:*:repository/aws-guardduty-agent-fargate", # agent of GuardDuty
    ]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.tasks.arn}:*"]
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = concat(values(local.db_secret), [for database in values(module.database) : database.master_secret_arn])
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = [module.key["secrets"].arn]
  }
}

resource "aws_iam_role" "tasks_execution" {
  name               = "${local.prefix}-tasks-execution"
  assume_role_policy = data.aws_iam_policy_document.tasks_assume.json
}

resource "aws_iam_role_policy" "tasks_execution" {
  name   = "start"
  role   = aws_iam_role.tasks_execution.id
  policy = data.aws_iam_policy_document.tasks_execution.json
}

data "aws_iam_policy_document" "toolbox" {
  source_policy_documents = [data.aws_iam_policy_document.kafka_toolbox.json]
  statement {
    sid = "RecordedSession"
    actions = [
      "ssmmessages:CreateControlChannel", "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel", "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "WriteSessionLog"
    actions   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.sessions.arn}:*"]
  }
  statement {
    sid       = "FindSessionLog"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
  statement {
    sid       = "SessionKey"
    actions   = ["kms:Decrypt"]
    resources = [module.key["logs"].arn]
  }
}

resource "aws_iam_role" "toolbox" {
  name               = "${local.prefix}-toolbox"
  assume_role_policy = data.aws_iam_policy_document.tasks_assume.json
}

resource "aws_iam_role_policy" "toolbox" {
  name   = "emergency"
  role   = aws_iam_role.toolbox.id
  policy = data.aws_iam_policy_document.toolbox.json
}

locals {
  migrations = {
    crm = { user = "crm_migrate", command = ["/app/start", "migrate"] }
    # The tables of reports belong to the CRM as well.
    reports    = { user = "reports_migrate", command = ["/app/start", "migrate", "reports"], image = "crm" }
    wordpress  = { user = "wordpress_migrate", command = ["/app/start", "migrate"] }
    evaluation = { user = "evaluation_migrate", command = ["/app/start", "migrate"] }
  }
  migration_digests = merge(var.images, var.migration_images)

  tasks = merge(
    {
      for name, migration in local.migrations : "migrate-${name}" => {
        image    = "${local.registry}/${try(migration.image, name)}@${local.migration_digests[try(migration.image, name)]}"
        command  = migration.command
        secrets  = { DATABASE_CREDENTIALS = local.db_secret[migration.user] }
        env      = { APP_ENVIRONMENT = var.environment, APP_CELL = var.cell }
        role     = null
        readonly = true
      } if contains(keys(local.databases), name)
    },
    {
      for name, database in local.databases : "db-bootstrap-${name}" => {
        image = local.images["toolbox"]
        # The shell inserts passwords from the environment; they never appear in the definition.
        command = ["/bin/sh", "-ec", <<-EOT
          mariadb --host="$DB_HOST" --user="$DB_USER" --password="$DB_PASSWORD" --ssl <<SQL
          ${replace(replace(module.database[name].bootstrap_sql, "`", "\\`"), "\n", "\n          ")}
          SQL
        EOT
        ]
        secrets = merge(
          { DB_USER = "${module.database[name].master_secret_arn}:username::", DB_PASSWORD = "${module.database[name].master_secret_arn}:password::" },
          { for user in keys(database.users) : "PW_${user}" => "${local.db_secret[user]}:password::" },
        )
        env      = { DB_HOST = module.database[name].address }
        role     = null
        readonly = true
      }
    },
    {
      toolbox = {
        image = local.images["toolbox"]
        # Ends by itself after one hour.
        command  = ["/bin/sleep", "3600"]
        secrets  = {}
        env      = { KAFKA_BROKERS = module.kafka.bootstrap_brokers, CLICKHOUSE_URL = module.clickhouse.url, CACHE_HOST = module.cache.address, DB_HOSTS = join(",", [for database in values(module.database) : database.address]) }
        role     = aws_iam_role.toolbox.arn
        readonly = false
      }
    },
  )
}

resource "aws_ecs_task_definition" "task" {
  for_each                 = local.tasks
  family                   = "${local.prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.tasks_execution.arn
  task_role_arn            = each.value.role

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }
  volume {
    name = "tmp"
  }
  container_definitions = jsonencode([{
    name                   = each.key
    image                  = each.value.image
    essential              = true
    command                = each.value.command
    readonlyRootFilesystem = each.value.readonly
    linuxParameters        = { initProcessEnabled = true, capabilities = { drop = ["ALL"] } }
    mountPoints            = [{ sourceVolume = "tmp", containerPath = "/tmp", readOnly = false }]
    environment            = [for key in sort(keys(each.value.env)) : { name = key, value = each.value.env[key] }]
    secrets                = [for key in sort(keys(each.value.secrets)) : { name = key, valueFrom = each.value.secrets[key] }]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.tasks.name
        awslogs-region        = var.region
        awslogs-stream-prefix = each.key
      }
    }
  }])
}

# Every use of direct access raises an alarm at once.
resource "aws_cloudwatch_event_rule" "direct_access" {
  name        = "${local.prefix}-direct-access"
  description = "Somebody entered a server or container, or started the toolbox"
  event_pattern = jsonencode({
    source      = ["aws.ssm", "aws.ecs"]
    detail-type = ["AWS API Call via CloudTrail"]
    detail = {
      eventName = ["StartSession", "ExecuteCommand", "RunTask"]
      # Migrations of the pipeline are expected.
      userIdentity = { arn = [{ "anything-but" = { wildcard = "*-pipeline-task/*" } }] }
    }
  })
}

resource "aws_cloudwatch_event_target" "direct_access" {
  rule = aws_cloudwatch_event_rule.direct_access.name
  arn  = local.topics["critical"]
  input_transformer {
    input_paths = {
      who   = "$.detail.userIdentity.arn"
      what  = "$.detail.eventName"
      time  = "$.time"
      event = "$.detail.eventID"
    }
    input_template = "\"Direct access in ${local.prefix}: <what> by <who> at <time>, event <event>. Expected only during an incident.\""
  }
}
