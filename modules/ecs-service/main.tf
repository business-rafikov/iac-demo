# One service in ECS Fargate: own role, own security group, own limits.
# Images are plain OCI images (built with Podman) and are always given by digest.
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  full_name = "${var.prefix}-${var.name}"
  canary    = var.load_balancer != null && var.canary_percent > 0
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/${var.prefix}/services/${var.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn
}

# --- Firewall ----------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  count                        = var.load_balancer == null ? 0 : 1
  security_group_id            = var.security_group_id
  referenced_security_group_id = var.load_balancer.security_group_id
  description                  = "From the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
}

resource "aws_vpc_security_group_ingress_rule" "network_target" {
  count                        = var.network_target == null ? 0 : 1
  security_group_id            = var.security_group_id
  referenced_security_group_id = var.network_target.security_group_id
  description                  = "From the network load balancer"
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
}

resource "aws_vpc_security_group_egress_rule" "internal" {
  security_group_id = var.security_group_id
  description       = "Inside the network; targets decide by their own groups"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 65535
}

resource "aws_vpc_security_group_egress_rule" "s3" {
  security_group_id = var.security_group_id
  description       = "S3 through the private endpoint, also for image layers"
  prefix_list_id    = var.s3_prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "dynamodb" {
  count             = var.uses_dynamodb ? 1 : 0
  security_group_id = var.security_group_id
  description       = "DynamoDB through the private endpoint"
  prefix_list_id    = var.dynamodb_prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "internet" {
  count             = var.internet_egress ? 1 : 0
  security_group_id = var.security_group_id
  description       = "External services; names are limited by the DNS firewall"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# --- Rights ------------------------------------------------------------------

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Execution role: starts the container, reads only the secrets of this service.
data "aws_iam_policy_document" "execution" {
  statement {
    sid       = "RegistryLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid     = "PullImage"
    actions = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [
      "arn:aws:ecr:${data.aws_region.current.region}:${var.registry_account_id}:repository/*",
      # GuardDuty adds its agent to every task; AWS keeps the image in accounts of its own.
      "arn:aws:ecr:${data.aws_region.current.region}:*:repository/aws-guardduty-agent-fargate",
    ]
  }
  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.this.arn}:*"]
  }
  dynamic "statement" {
    for_each = length(var.secrets) > 0 ? [1] : []
    content {
      sid       = "ReadOwnSecrets"
      actions   = ["secretsmanager:GetSecretValue"]
      resources = distinct([for value in values(var.secrets) : join(":", slice(split(":", value), 0, 7))])
    }
  }
  dynamic "statement" {
    for_each = length(var.secrets) > 0 ? [1] : []
    content {
      sid       = "DecryptSecrets"
      actions   = ["kms:Decrypt"]
      resources = [var.secrets_kms_key_arn]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${local.full_name}-execution"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy" "execution" {
  name   = "start"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution.json
}

# Task role: what the program itself may do.
data "aws_iam_policy_document" "task" {
  source_policy_documents = var.task_policy_documents

  dynamic "statement" {
    for_each = var.backlog_target == null ? [] : [1]
    content {
      sid       = "ReportBacklog"
      actions   = ["cloudwatch:PutMetricData"]
      resources = ["*"]
      condition {
        test     = "StringEquals"
        variable = "cloudwatch:namespace"
        values   = [var.prefix]
      }
    }
  }
  dynamic "statement" {
    for_each = var.emergency_access ? [1] : []
    content {
      sid = "EmergencySession"
      actions = [
        "ssmmessages:CreateControlChannel", "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel", "ssmmessages:OpenDataChannel", "logs:DescribeLogGroups",
      ]
      resources = ["*"]
    }
  }
  # Sessions are recorded and encrypted with rights of the container; without them they do not start.
  dynamic "statement" {
    for_each = var.emergency_access ? [1] : []
    content {
      sid       = "EmergencySessionLog"
      actions   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
      resources = ["${var.sessions_log_arn}:*"]
    }
  }
  dynamic "statement" {
    for_each = var.emergency_access ? [1] : []
    content {
      sid       = "EmergencySessionKey"
      actions   = ["kms:Decrypt"]
      resources = [var.logs_kms_key_arn]
    }
  }
}

resource "aws_iam_role" "task" {
  name               = "${local.full_name}-task"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy" "task" {
  count  = length(var.task_policy_documents) > 0 || var.backlog_target != null || var.emergency_access ? 1 : 0
  name   = "application"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}

# --- Container ---------------------------------------------------------------

resource "aws_ecs_task_definition" "this" {
  family                   = local.full_name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  # The old version stays usable: a delivery that fails returns to it.
  skip_destroy = true

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  dynamic "volume" {
    for_each = { for index, path in var.writable_paths : "writable-${index}" => path }
    content {
      name = volume.key
    }
  }

  container_definitions = jsonencode([merge(
    {
      name      = var.name
      image     = var.image
      essential = true
      # The file system is read-only, except during documented emergency access.
      readonlyRootFilesystem = !var.emergency_access
      linuxParameters = {
        initProcessEnabled = true
        capabilities       = { drop = ["ALL"] }
      }
      portMappings = var.port == null ? [] : [{
        name          = var.name
        containerPort = var.port
        protocol      = "tcp"
        appProtocol   = var.app_protocol
      }]
      mountPoints = [for index, path in var.writable_paths : { sourceVolume = "writable-${index}", containerPath = path, readOnly = false }]
      environment = [for key in sort(keys(var.environment)) : { name = key, value = var.environment[key] }]
      secrets     = [for key in sort(keys(var.secrets)) : { name = key, valueFrom = var.secrets[key] }]
      stopTimeout = 60
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = data.aws_region.current.region
          awslogs-stream-prefix = "container"
          mode                  = "non-blocking"
          max-buffer-size       = "16m"
        }
      }
    },
    var.command == null ? {} : { command = var.command },
    var.health_command == null ? {} : {
      healthCheck = { command = var.health_command, interval = 15, timeout = 5, retries = 3, startPeriod = 60 }
    },
  )])
}

# --- Load balancer -----------------------------------------------------------
# Two target groups: ECS shifts a small share of the traffic to the new version first.

resource "aws_lb_target_group" "this" {
  for_each = var.load_balancer == null ? toset([]) : toset(["a", "b"])

  name                          = substr("${var.short_prefix}-${var.name}-${each.key}", 0, 32)
  port                          = var.port
  protocol                      = "HTTP"
  target_type                   = "ip"
  vpc_id                        = var.vpc_id
  deregistration_delay          = 60
  load_balancing_algorithm_type = "least_outstanding_requests"

  health_check {
    path                = var.load_balancer.health_path
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener_rule" "this" {
  count        = var.load_balancer == null ? 0 : 1
  listener_arn = var.load_balancer.listener_arn
  priority     = var.load_balancer.priority

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.this["a"].arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.this["b"].arn
        weight = 0
      }
    }
  }

  condition {
    host_header {
      values = var.load_balancer.hosts
    }
  }
  condition {
    path_pattern {
      values = var.load_balancer.paths
    }
  }

  lifecycle {
    # ECS changes the weights during a delivery.
    ignore_changes = [action]
  }
}

data "aws_iam_policy_document" "infrastructure_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "infrastructure" {
  count              = local.canary ? 1 : 0
  name               = "${local.full_name}-traffic"
  assume_role_policy = data.aws_iam_policy_document.infrastructure_assume.json
}

resource "aws_iam_role_policy_attachment" "infrastructure" {
  count      = local.canary ? 1 : 0
  role       = aws_iam_role.infrastructure[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

# Errors of the targets stop a delivery and bring the old version back.
resource "aws_cloudwatch_metric_alarm" "errors" {
  for_each            = aws_lb_target_group.this
  alarm_name          = "${local.full_name}-${each.key}-5xx"
  alarm_description   = "Server errors above 1 %. Runbook: claude/runbooks.md#service"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 1
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]

  metric_query {
    id          = "rate"
    expression  = "IF(requests > 50, 100 * errors / requests, 0)"
    label       = "Share of server errors"
    return_data = true
  }
  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.load_balancer.arn_suffix, TargetGroup = each.value.arn_suffix }
    }
  }
  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.load_balancer.arn_suffix, TargetGroup = each.value.arn_suffix }
    }
  }
}

# --- Service -----------------------------------------------------------------

resource "aws_ecs_service" "this" {
  name                          = var.name
  cluster                       = var.cluster_arn
  task_definition               = aws_ecs_task_definition.this.arn
  desired_count                 = var.min_tasks
  enable_execute_command        = var.emergency_access
  propagate_tags                = "SERVICE"
  availability_zone_rebalancing = var.single_instance ? "DISABLED" : "ENABLED"

  deployment_minimum_healthy_percent = var.single_instance ? 0 : 100
  deployment_maximum_percent         = var.single_instance ? 100 : 200
  health_check_grace_period_seconds  = var.load_balancer == null && var.network_target == null ? null : 60

  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    base              = var.spot_share == 0 ? 0 : var.min_tasks
    weight            = 100 - var.spot_share
  }
  dynamic "capacity_provider_strategy" {
    for_each = var.spot_share > 0 ? [1] : []
    content {
      capacity_provider = "FARGATE_SPOT"
      weight            = var.spot_share
    }
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [var.security_group_id]
    assign_public_ip = false
  }

  deployment_configuration {
    strategy             = local.canary ? "CANARY" : "ROLLING"
    bake_time_in_minutes = local.canary ? var.bake_minutes : null
    dynamic "canary_configuration" {
      for_each = local.canary ? [1] : []
      content {
        canary_percent              = var.canary_percent
        canary_bake_time_in_minutes = var.bake_minutes
      }
    }
  }

  # Rolling deliveries stop when new tasks do not start. Canary deliveries use the alarms below.
  dynamic "deployment_circuit_breaker" {
    for_each = local.canary ? [] : [1]
    content {
      enable   = true
      rollback = true
    }
  }

  dynamic "alarms" {
    for_each = var.load_balancer == null ? [] : [1]
    content {
      enable      = true
      rollback    = true
      alarm_names = [for alarm in aws_cloudwatch_metric_alarm.errors : alarm.alarm_name]
    }
  }

  dynamic "load_balancer" {
    for_each = var.load_balancer == null ? [] : [1]
    content {
      target_group_arn = aws_lb_target_group.this["a"].arn
      container_name   = var.name
      container_port   = var.port
      dynamic "advanced_configuration" {
        for_each = local.canary ? [1] : []
        content {
          alternate_target_group_arn = aws_lb_target_group.this["b"].arn
          production_listener_rule   = aws_lb_listener_rule.this[0].arn
          role_arn                   = aws_iam_role.infrastructure[0].arn
        }
      }
    }
  }

  dynamic "load_balancer" {
    for_each = var.network_target == null ? [] : [1]
    content {
      target_group_arn = var.network_target.arn
      container_name   = var.name
      container_port   = var.port
    }
  }

  # Encrypted connections between services with short-lived certificates.
  service_connect_configuration {
    enabled   = true
    namespace = var.service_connect.namespace_arn
    dynamic "service" {
      for_each = var.internal_dns_name == null ? [] : [1]
      content {
        port_name      = var.name
        discovery_name = var.name
        client_alias {
          dns_name = var.internal_dns_name
          port     = var.port
        }
        tls {
          kms_key  = var.service_connect.kms_key_arn
          role_arn = var.service_connect.tls_role_arn
          issuer_cert_authority {
            aws_pca_authority_arn = var.service_connect.private_ca_arn
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [desired_count]
  }

  depends_on = [
    aws_iam_role_policy.execution,
    aws_iam_role_policy.task,
    aws_iam_role_policy_attachment.infrastructure,
  ]
}

# --- Autoscaling -------------------------------------------------------------

resource "aws_appautoscaling_target" "this" {
  # A single one never grows, but outside working hours it stops like the others.
  count              = var.single_instance && var.office_hours == null ? 0 : 1
  service_namespace  = "ecs"
  resource_id        = "service/${var.cluster_name}/${aws_ecs_service.this.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = var.min_tasks
  max_capacity       = var.max_tasks
}

resource "aws_appautoscaling_policy" "utilization" {
  for_each = var.single_instance ? {} : {
    cpu    = { metric = "ECSServiceAverageCPUUtilization", target = var.cpu_target }
    memory = { metric = "ECSServiceAverageMemoryUtilization", target = 70 }
  }
  name               = "${local.full_name}-${each.key}"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = each.value.target
    scale_out_cooldown = 30
    scale_in_cooldown  = 300
    predefined_metric_specification {
      predefined_metric_type = each.value.metric
    }
  }
}

# Workers: waiting jobs per running task, reported by the application.
resource "aws_appautoscaling_policy" "backlog" {
  count              = var.backlog_target == null || var.single_instance ? 0 : 1
  name               = "${local.full_name}-backlog"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.backlog_target
    scale_out_cooldown = 30
    scale_in_cooldown  = 300
    customized_metric_specification {
      namespace   = var.prefix
      metric_name = "BacklogPerTask"
      statistic   = "Average"
      dimensions {
        name  = "Service"
        value = var.name
      }
    }
  }
}

# Learns the daily pattern and adds tasks before the load arrives.
resource "aws_appautoscaling_policy" "predictive" {
  count              = var.predictive_scaling && !var.single_instance ? 1 : 0
  name               = "${local.full_name}-predictive"
  policy_type        = "PredictiveScaling"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension

  predictive_scaling_policy_configuration {
    mode                         = "ForecastAndScale"
    max_capacity_breach_behavior = "HonorMaxCapacity"
    scheduling_buffer_time       = 300
    metric_specification {
      target_value = var.cpu_target
      predefined_metric_pair_specification {
        predefined_metric_type = "ECSServiceCPUUtilization"
      }
    }
  }
}

# Development and testing run only during working hours.
resource "aws_appautoscaling_scheduled_action" "office_hours" {
  for_each = var.office_hours == null ? {} : {
    start = { schedule = var.office_hours.start, min = var.min_tasks, max = var.max_tasks }
    stop  = { schedule = var.office_hours.stop, min = 0, max = 0 }
  }
  name               = "${local.full_name}-${each.key}"
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  schedule           = each.value.schedule
  timezone           = var.office_hours.timezone
  scalable_target_action {
    min_capacity = each.value.min
    max_capacity = each.value.max
  }
}

# The upper limit protects the budget; reaching it needs a decision.
resource "aws_cloudwatch_metric_alarm" "at_maximum" {
  count               = var.single_instance || var.office_hours != null ? 0 : 1
  alarm_name          = "${local.full_name}-at-maximum"
  alarm_description   = "Highest number of tasks reached for 15 minutes. Runbook: claude/runbooks.md#scaling"
  namespace           = "ECS/ContainerInsights"
  metric_name         = "RunningTaskCount"
  dimensions          = { ClusterName = var.cluster_name, ServiceName = var.name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.max_tasks
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
