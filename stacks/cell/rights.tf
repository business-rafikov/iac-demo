# IAM policies of programs. Services pick them by name in the table of services.
locals {
  # Topics by service. A service that is not named here only records audit events.
  topics_written = {
    wordpress-web      = ["ecom.*"]
    wordpress-admin    = ["ecom.*"]
    wordpress-webhooks = ["ecom.payments"]
    crm-web            = ["crm.*"]
    crm-api            = ["crm.*", "ecom.*"]
    crm-webhooks       = ["ecom.payments", "crm.changes"]
    crm-worker         = ["crm.*", "ecom.*"]
    crm-scheduler      = ["crm.jobs"]
    crm-jobs           = ["crm.*", "ecom.*"]
    crm-locations      = ["crm.changes"]
    mobile-api         = ["ecom.*"]
    rag-agent          = ["ai.conversations"]
    evaluation         = ["ai.evaluations"]
  }
  topics_read = {
    crm-worker = ["ecom.*", "crm.*", "ai.*"]
    rag-agent  = ["ecom.customer-events", "crm.changes"]
    evaluation = ["ai.conversations"]
    logging    = ["*"]
  }
}

data "aws_iam_policy_document" "kafka" {
  for_each = toset([for name in local.service_names : name if name != "otel-collector"])
  statement {
    sid       = "Connect"
    actions   = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster", "kafka-cluster:WriteDataIdempotently"]
    resources = [module.kafka.arn]
  }
  statement {
    sid       = "Write"
    actions   = ["kafka-cluster:DescribeTopic", "kafka-cluster:WriteData"]
    resources = [for topic in concat(lookup(local.topics_written, each.key, []), ["platform.audit"]) : "${module.kafka.topic_arn_prefix}/${topic}"]
  }
  dynamic "statement" {
    for_each = contains(keys(local.topics_read), each.key) ? [1] : []
    content {
      sid       = "Read"
      actions   = ["kafka-cluster:DescribeTopic", "kafka-cluster:ReadData"]
      resources = [for topic in local.topics_read[each.key] : "${module.kafka.topic_arn_prefix}/${topic}"]
    }
  }
  dynamic "statement" {
    for_each = contains(keys(local.topics_read), each.key) ? [1] : []
    content {
      sid       = "OwnConsumerGroups"
      actions   = ["kafka-cluster:AlterGroup", "kafka-cluster:DescribeGroup"]
      resources = ["${module.kafka.group_arn_prefix}/${each.key}*"]
    }
  }
}

# Emergency toolbox: look at events, never write them.
data "aws_iam_policy_document" "kafka_toolbox" {
  statement {
    sid       = "Look"
    actions   = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster", "kafka-cluster:DescribeTopic", "kafka-cluster:ReadData"]
    resources = [module.kafka.arn, "${module.kafka.topic_arn_prefix}/*"]
  }
  statement {
    sid       = "LookAtGroups"
    actions   = ["kafka-cluster:DescribeGroup"]
    resources = ["${module.kafka.group_arn_prefix}/*"]
  }
  statement {
    sid       = "OwnConsumerGroups"
    actions   = ["kafka-cluster:AlterGroup"]
    resources = ["${module.kafka.group_arn_prefix}/toolbox-*"]
  }
}

# Catalog exports between cells. The policy of the bucket permits writing only to the cell
# that owns the catalog.
data "aws_iam_policy_document" "exchange" {
  statement {
    sid       = "CatalogExchange"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["arn:aws:s3:::${local.exchange_bucket}/*"]
  }
}

data "aws_iam_policy_document" "flags" {
  statement {
    sid       = "ReadFeatureFlags"
    actions   = ["appconfig:StartConfigurationSession", "appconfig:GetLatestConfiguration"]
    resources = [module.feature_flags.arn]
  }
}

data "aws_iam_policy_document" "bucket" {
  for_each = { media = module.media.arn, files = module.files.arn }
  statement {
    sid       = "Objects${title(each.key)}"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${each.value}/*"]
  }
  statement {
    sid       = "List${title(each.key)}"
    actions   = ["s3:ListBucket"]
    resources = [each.value]
  }
  statement {
    sid       = "Key${title(each.key)}"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [module.key["data"].arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.region}.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "telemetry" {
  statement {
    sid       = "WriteMetrics"
    actions   = ["aps:RemoteWrite"]
    resources = [module.observability.prometheus_arn]
  }
  statement {
    sid       = "WriteTraces"
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }
}

locals {
  exchange_bucket = "${var.common.project}-catalog-exchange-${local.shared_id}"
  policies = {
    exchange  = data.aws_iam_policy_document.exchange.json
    flags     = data.aws_iam_policy_document.flags.json
    media     = data.aws_iam_policy_document.bucket["media"].json
    files     = data.aws_iam_policy_document.bucket["files"].json
    ai        = data.aws_iam_policy_document.ai.json
    directory = data.aws_iam_policy_document.directory.json
    reports   = data.aws_iam_policy_document.reports.json
    telemetry = data.aws_iam_policy_document.telemetry.json
  }
}

# --- AI models ---------------------------------------------------------------

locals {
  # "eu.anthropic.model" is a profile that uses several regions of one area; the model
  # itself is "anthropic.model".
  ai_models = {
    for key, name in merge(var.ai.models, lookup(var.ai.only, var.account, {})) : key => {
      base               = name
      id                 = "${var.ai.areas[var.account]}.${name}"
      hourly_token_limit = var.ai.hourly_token_limits[var.environment == "production" ? "production" : "other"][key]
    }
  }
}

data "aws_iam_policy_document" "ai" {
  statement {
    sid     = "InvokeTheTwoModels"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = flatten([
      for model in values(local.ai_models) : [
        "arn:aws:bedrock:${var.region}:${local.account_id}:inference-profile/${model.id}",
        "arn:aws:bedrock:*::foundation-model/${model.base}",
        "arn:aws:bedrock:::foundation-model/${model.base}",
      ]
    ])
  }
  statement {
    sid       = "ApplyGuardrail"
    actions   = ["bedrock:ApplyGuardrail"]
    resources = [aws_bedrock_guardrail.this.guardrail_arn]
  }
}

resource "aws_bedrock_guardrail" "this" {
  name                      = local.prefix
  description               = "Protection of helpdesk and customer workflows"
  blocked_input_messaging   = "I cannot help with this request. Please contact our support team."
  blocked_outputs_messaging = "I cannot answer this. Please contact our support team."

  content_policy_config {
    dynamic "filters_config" {
      for_each = ["HATE", "INSULTS", "SEXUAL", "VIOLENCE", "MISCONDUCT"]
      content {
        type            = filters_config.value
        input_strength  = "HIGH"
        output_strength = "HIGH"
      }
    }
    filters_config {
      type            = "PROMPT_ATTACK"
      input_strength  = "HIGH"
      output_strength = "NONE"
    }
  }
  sensitive_information_policy_config {
    dynamic "pii_entities_config" {
      for_each = ["CREDIT_DEBIT_CARD_NUMBER", "CREDIT_DEBIT_CARD_CVV", "PASSWORD"]
      content {
        type   = pii_entities_config.value
        action = "BLOCK"
      }
    }
  }
}

resource "aws_bedrock_guardrail_version" "this" {
  guardrail_arn = aws_bedrock_guardrail.this.guardrail_arn
  description   = "Released version"
  skip_destroy  = true # running containers still use the old version

  lifecycle {
    # Without this a changed guardrail would stay a draft that nobody uses.
    replace_triggered_by  = [aws_bedrock_guardrail.this]
    create_before_destroy = true
  }
}
