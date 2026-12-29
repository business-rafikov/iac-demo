# Sources of data and dashboards of Grafana in one cell.
locals {
  prefix          = "${var.common.project}-${var.cell}"
  clickhouse_host = "clickhouse.internal.${var.cell}.${var.common.domain}"
}

data "aws_prometheus_workspaces" "this" {
  alias_prefix = local.prefix
}

data "aws_prometheus_workspace" "this" {
  workspace_id = one(data.aws_prometheus_workspaces.this.workspace_ids)
}

resource "grafana_data_source" "prometheus" {
  name       = "Metrics"
  type       = "prometheus"
  uid        = "metrics"
  url        = data.aws_prometheus_workspace.this.prometheus_endpoint
  is_default = true
  json_data_encoded = jsonencode({
    httpMethod    = "POST"
    sigV4Auth     = true
    sigV4AuthType = "ec2_iam_role"
    sigV4Region   = var.region
  })
}

resource "grafana_data_source" "cloudwatch" {
  name = "AWS and Kafka servers"
  type = "cloudwatch"
  uid  = "cloudwatch"
  json_data_encoded = jsonencode({
    authType      = "ec2_iam_role"
    defaultRegion = var.region
  })
}

# Logs, and the content of all Kafka topics, which the logging service writes to ClickHouse.
# The password of the read-only user "grafana" is entered once in Grafana, so that it never
# appears in the state of Terraform.
resource "grafana_data_source" "clickhouse" {
  name = "Logs and events"
  type = "grafana-clickhouse-datasource"
  uid  = "clickhouse"
  json_data_encoded = jsonencode({
    host            = local.clickhouse_host
    port            = 8443
    protocol        = "http"
    secure          = true
    username        = "grafana"
    defaultDatabase = "logs"
  })
  lifecycle {
    ignore_changes = [secure_json_data_encoded]
  }
}

resource "grafana_folder" "this" {
  title = "Ecommerce system"
  uid   = var.common.project
}

locals {
  metrics    = { type = "prometheus", uid = "metrics" }
  cloudwatch = { type = "cloudwatch", uid = "cloudwatch" }
  clickhouse = { type = "grafana-clickhouse-datasource", uid = "clickhouse" }

  # One line per panel; the position follows from the order, two panels in a row.
  dashboards = {
    business = {
      title = "Business operations"
      panels = [
        { title = "Orders per minute", unit = "short", query = "sum(rate(business_operations_total{operation=\"order\"}[5m])) * 60", legend = "orders" },
        { title = "Failed operations", unit = "percentunit", query = "sum by (operation) (rate(business_operations_total{result=\"failed\"}[10m])) / sum by (operation) (rate(business_operations_total[10m]))", legend = "{{operation}}" },
        { title = "Webhooks by result", unit = "short", query = "sum by (provider, result) (rate(webhook_received_total[5m])) * 60", legend = "{{provider}} {{result}}" },
        { title = "Differences between payment records", unit = "short", query = "sum(increase(financial_mismatch_total[1h]))", legend = "differences" },
      ]
    }
    services = {
      title = "Services"
      panels = [
        { title = "Requests per second", unit = "reqps", query = "service:requests:rate5m", legend = "{{service_name}}" },
        { title = "Share of errors", unit = "percentunit", query = "service:errors:ratio5m", legend = "{{service_name}}" },
        { title = "Response time, 95 %", unit = "s", query = "histogram_quantile(0.95, sum by (service_name, le) (rate(http_server_request_duration_seconds_bucket[5m])))", legend = "{{service_name}}" },
        { title = "Response time, 99 %", unit = "s", query = "histogram_quantile(0.99, sum by (service_name, le) (rate(http_server_request_duration_seconds_bucket[5m])))", legend = "{{service_name}}" },
      ]
    }
    jobs = {
      title = "CRM scheduler and jobs"
      panels = [
        { title = "Jobs per hour", unit = "short", query = "sum by (queue, result) (rate(jobs_processed_total[10m])) * 3600", legend = "{{queue}} {{result}}" },
        { title = "Waiting jobs", unit = "short", query = "max by (queue) (jobs_waiting)", legend = "{{queue}}" },
        { title = "Age of the oldest waiting job", unit = "s", query = "max by (queue) (jobs_oldest_waiting_seconds)", legend = "{{queue}}" },
        { title = "Time since the last run of the scheduler", unit = "s", query = "time() - max(scheduler_last_run_timestamp_seconds)", legend = "scheduler" },
      ]
    }
    ai = {
      title = "AI models"
      panels = [
        { title = "Requests by model", unit = "reqps", query = "sum by (model, result) (rate(ai_requests_total[5m]))", legend = "{{model}} {{result}}" },
        { title = "Tokens by model and direction", unit = "short", query = "sum by (model, direction) (rate(ai_tokens_total[5m])) * 60", legend = "{{model}} {{direction}}" },
        { title = "Evaluation score", unit = "short", query = "avg by (model, workflow) (ai_evaluation_score)", legend = "{{model}} {{workflow}}" },
        { title = "Highest use by one customer", unit = "short", query = "max(ai_tokens_per_customer_hour)", legend = "tokens per hour" },
      ]
    }
  }
}

resource "grafana_dashboard" "metrics" {
  for_each  = local.dashboards
  folder    = grafana_folder.this.uid
  overwrite = true
  config_json = jsonencode({
    uid      = "${var.common.project}-${each.key}"
    title    = each.value.title
    timezone = "utc"
    refresh  = "1m"
    time     = { from = "now-6h", to = "now" }
    panels = [
      for index, panel in each.value.panels : {
        id          = index + 1
        title       = panel.title
        type        = "timeseries"
        datasource  = local.metrics
        gridPos     = { x = index % 2 * 12, y = floor(index / 2) * 9, w = 12, h = 9 }
        fieldConfig = { defaults = { unit = panel.unit, min = 0 }, overrides = [] }
        targets     = [{ refId = "A", expr = panel.query, legendFormat = panel.legend, datasource = local.metrics }]
      }
    ]
  })
}

resource "grafana_dashboard" "logs" {
  folder    = grafana_folder.this.uid
  overwrite = true
  config_json = jsonencode({
    uid      = "${var.common.project}-logs"
    title    = "Logs and events"
    timezone = "utc"
    time     = { from = "now-1h", to = "now" }
    panels = [
      {
        id      = 1, title = "Records by service", type = "timeseries", datasource = local.clickhouse
        gridPos = { x = 0, y = 0, w = 12, h = 9 }
        targets = [{
          refId  = "A", datasource = local.clickhouse, format = 0, queryType = "sql"
          rawSql = "SELECT toStartOfMinute(time) AS minute, service, count() AS records FROM logs.events WHERE $__timeFilter(time) GROUP BY minute, service ORDER BY minute"
        }]
      },
      {
        id      = 2, title = "Incoming data of Kafka", type = "timeseries", datasource = local.cloudwatch
        gridPos = { x = 12, y = 0, w = 12, h = 9 }
        targets = [{
          refId      = "A", datasource = local.cloudwatch, queryMode = "Metrics", region = var.region
          namespace  = "AWS/Kafka", metricName = "BytesInPerSec", statistic = "Average", period = "60"
          matchExact = false, dimensions = { "Cluster Name" = local.prefix, "Broker ID" = "*" }
        }]
      },
      {
        id      = 3, title = "Newest errors", type = "table", datasource = local.clickhouse
        gridPos = { x = 0, y = 9, w = 24, h = 12 }
        targets = [{
          refId  = "A", datasource = local.clickhouse, format = 1, queryType = "sql"
          rawSql = "SELECT * FROM logs.events WHERE $__timeFilter(time) AND level IN ('error', 'fatal') ORDER BY time DESC LIMIT 200"
        }]
      },
    ]
  })
}
