# Alarms on managed services. Two levels where the table of thresholds has two.
locals {
  critical = [aws_sns_topic.this["critical"].arn]
  warning  = [aws_sns_topic.this["warning"].arn]

  database_alarms = {
    cpu-warning          = { metric = "CPUUtilization", threshold = 65, periods = 3, operator = "GreaterThanThreshold", topic = local.warning }
    cpu-critical         = { metric = "CPUUtilization", threshold = 85, periods = 2, operator = "GreaterThanThreshold", topic = local.critical }
    connections-warning  = { metric = "DatabaseConnections", threshold = var.database_max_connections * 0.6, periods = 3, operator = "GreaterThanThreshold", topic = local.warning }
    connections-critical = { metric = "DatabaseConnections", threshold = var.database_max_connections * 0.9, periods = 1, operator = "GreaterThanThreshold", topic = local.critical }
    memory               = { metric = "FreeableMemory", threshold = 256 * 1024 * 1024, periods = 3, operator = "LessThanThreshold", topic = local.warning }
    read-latency         = { metric = "ReadLatency", threshold = 0.02, periods = 3, operator = "GreaterThanThreshold", topic = local.warning }
  }
  database_alarm_pairs = merge([
    for database, storage_gb in var.database_identifiers : {
      for name, alarm in merge(local.database_alarms, {
        # Disks grow by themselves when less than 10 % is free: 5 % means that they no longer do.
        storage = { metric = "FreeStorageSpace", threshold = floor(storage_gb * 0.05 * 1024 * 1024 * 1024), periods = 1, operator = "LessThanThreshold", topic = local.critical }
      }) : "${database}-${name}" => merge(alarm, { database = database })
    }
  ]...)
}

resource "aws_cloudwatch_metric_alarm" "database" {
  for_each            = local.database_alarm_pairs
  alarm_name          = "${each.key}-db"
  alarm_description   = "Runbook: claude/runbooks.md#database"
  namespace           = "AWS/RDS"
  metric_name         = each.value.metric
  dimensions          = { DBInstanceIdentifier = each.value.database }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = each.value.periods
  threshold           = each.value.threshold
  comparison_operator = each.value.operator
  # Databases outside production are stopped at night.
  treat_missing_data = var.always_on ? "breaching" : "notBreaching"
  alarm_actions      = each.value.topic
  ok_actions         = each.value.topic
}

resource "aws_cloudwatch_metric_alarm" "replica_lag" {
  for_each            = toset(var.replica_identifiers)
  alarm_name          = "${each.key}-lag"
  alarm_description   = "Replica more than 30 s behind. Runbook: claude/runbooks.md#database"
  namespace           = "AWS/RDS"
  metric_name         = "ReplicaLag"
  dimensions          = { DBInstanceIdentifier = each.key }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  threshold           = 30
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.critical
  ok_actions          = local.critical
}

resource "aws_cloudwatch_metric_alarm" "cache" {
  for_each = merge([
    for node in var.cache_nodes : {
      "${node}-memory" = { node = node, metric = "DatabaseMemoryUsagePercentage", threshold = 85 }
      "${node}-cpu"    = { node = node, metric = "EngineCPUUtilization", threshold = 80 }
    }
  ]...)
  alarm_name          = each.key
  alarm_description   = "Runbook: claude/runbooks.md#cache"
  namespace           = "AWS/ElastiCache"
  metric_name         = each.value.metric
  dimensions          = { CacheClusterId = each.value.node }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = each.value.threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.warning
  ok_actions          = local.warning
}

resource "aws_cloudwatch_metric_alarm" "kafka_offline" {
  alarm_name          = "${var.name}-kafka-offline-partitions"
  alarm_description   = "Events cannot be written. Runbook: claude/runbooks.md#kafka"
  namespace           = "AWS/Kafka"
  metric_name         = "OfflinePartitionsCount"
  dimensions          = { "Cluster Name" = var.kafka_cluster_name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.critical
  ok_actions          = local.critical
}

resource "aws_cloudwatch_metric_alarm" "kafka_disk" {
  for_each            = toset(["1", "2", "3"])
  alarm_name          = "${var.name}-kafka-disk-${each.key}"
  alarm_description   = "Disk of a broker above 85 %. Runbook: claude/runbooks.md#kafka"
  namespace           = "AWS/Kafka"
  metric_name         = "KafkaDataLogsDiskUsed"
  dimensions          = { "Cluster Name" = var.kafka_cluster_name, "Broker ID" = each.key }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 85
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.critical
  ok_actions          = local.critical
}

# --- Edge: what customers see ------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "edge_errors" {
  for_each            = var.distribution_ids
  region              = "us-east-1"
  alarm_name          = "${var.name}-${each.key}-5xx"
  alarm_description   = "Customers see server errors. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/CloudFront"
  metric_name         = "5xxErrorRate"
  dimensions          = { DistributionId = each.value, Region = "Global" }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold           = 1
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.global["critical"].arn]
  ok_actions          = [aws_sns_topic.global["critical"].arn]
}

resource "aws_cloudwatch_metric_alarm" "cache_hit_ratio" {
  region              = "us-east-1"
  alarm_name          = "${var.name}-cache-hit-ratio"
  alarm_description   = "Less than half of the website comes from the cache. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/CloudFront"
  metric_name         = "CacheHitRate"
  dimensions          = { DistributionId = var.distribution_ids["website"], Region = "Global" }
  statistic           = "Average"
  period              = 3600
  evaluation_periods  = 3
  threshold           = 50
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.global["warning"].arn]
  ok_actions          = [aws_sns_topic.global["warning"].arn]
}

# Sudden growth of requests: an attack or an endless loop.
resource "aws_cloudwatch_metric_alarm" "request_anomaly" {
  for_each            = var.distribution_ids
  region              = "us-east-1"
  alarm_name          = "${var.name}-${each.key}-unusual-requests"
  alarm_description   = "Unusually many requests. Runbook: claude/runbooks.md#overuse"
  comparison_operator = "GreaterThanUpperThreshold"
  evaluation_periods  = 3
  threshold_metric_id = "usual"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.global["critical"].arn]
  ok_actions          = [aws_sns_topic.global["critical"].arn]
  metric_query {
    id          = "usual"
    expression  = "ANOMALY_DETECTION_BAND(requests, 4)"
    label       = "Usual requests"
    return_data = true
  }
  metric_query {
    id          = "requests"
    return_data = true
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "Requests"
      period      = 300
      stat        = "Sum"
      dimensions  = { DistributionId = each.value, Region = "Global" }
    }
  }
}

# View from outside, from several regions.
resource "aws_route53_health_check" "this" {
  for_each          = var.health_checks
  type              = "HTTPS"
  fqdn              = each.value.host
  resource_path     = each.value.path
  port              = 443
  request_interval  = 30
  failure_threshold = 3
  measure_latency   = true
  regions           = ["us-east-1", "eu-west-1", "ap-southeast-2"]
  tags              = { Name = "${var.name}-${each.key}" }
}

resource "aws_cloudwatch_metric_alarm" "health" {
  for_each            = aws_route53_health_check.this
  region              = "us-east-1"
  alarm_name          = "${var.name}-${each.key}-unreachable"
  alarm_description   = "Not reachable from outside. Runbook: claude/runbooks.md#edge"
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  dimensions          = { HealthCheckId = each.value.id }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.global["critical"].arn]
  ok_actions          = [aws_sns_topic.global["critical"].arn]
}

# --- Overuse of resources ----------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "logs_growth" {
  alarm_name          = "${var.name}-logs-growth"
  alarm_description   = "Unusually many logs, often an endless loop. Runbook: claude/runbooks.md#overuse"
  comparison_operator = "GreaterThanUpperThreshold"
  evaluation_periods  = 2
  threshold_metric_id = "usual"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.warning
  ok_actions          = local.warning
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
      namespace   = "AWS/Logs"
      metric_name = "IncomingBytes"
      period      = 3600
      stat        = "Sum"
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "ai_tokens" {
  for_each            = var.ai_hourly_token_limits
  alarm_name          = "${var.name}-ai-tokens-${each.key}"
  alarm_description   = "80 % of the hourly token limit used. Runbook: claude/runbooks.md#ai"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = each.value.limit * 0.8
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.critical
  ok_actions          = local.critical
  metric_query {
    id          = "total"
    expression  = "SUM(METRICS())"
    label       = "Tokens per hour"
    return_data = true
  }
  dynamic "metric_query" {
    for_each = { input = "InputTokenCount", output = "OutputTokenCount" }
    content {
      id = metric_query.key
      metric {
        namespace   = "AWS/Bedrock"
        metric_name = metric_query.value
        period      = 3600
        stat        = "Sum"
        dimensions  = { ModelId = each.value.model_id }
      }
    }
  }
}

# --- Overview for people without access to Grafana ---------------------------

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name
  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title   = "Server errors at the edge, percent", region = "us-east-1", stat = "Average", period = 60, view = "timeSeries"
          metrics = [for name, id in var.distribution_ids : ["AWS/CloudFront", "5xxErrorRate", "DistributionId", id, "Region", "Global", { label = name }]]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title   = "Requests at the edge", region = "us-east-1", stat = "Sum", period = 60, view = "timeSeries"
          metrics = [for name, id in var.distribution_ids : ["AWS/CloudFront", "Requests", "DistributionId", id, "Region", "Global", { label = name }]]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 12, height = 6
        properties = {
          title   = "Database CPU, percent", region = data.aws_region.current.region, stat = "Average", period = 60, view = "timeSeries"
          metrics = [for id in concat(keys(var.database_identifiers), var.replica_identifiers) : ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", id]]
        }
      },
      {
        type = "metric", x = 12, y = 6, width = 12, height = 6
        properties = {
          title   = "Running tasks", region = data.aws_region.current.region, stat = "Average", period = 60, view = "timeSeries"
          metrics = [for service in var.service_names : ["ECS/ContainerInsights", "RunningTaskCount", "ClusterName", var.cluster_name, "ServiceName", service]]
        }
      },
    ]
  })
}
