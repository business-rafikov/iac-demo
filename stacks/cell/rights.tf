# IAM policies of programs. Services pick them by name in the table of services.
data "aws_iam_policy_document" "kafka" {
  statement {
    sid       = "Connect"
    actions   = ["kafka-cluster:Connect", "kafka-cluster:DescribeCluster"]
    resources = [module.kafka.arn]
  }
  statement {
    sid       = "Topics"
    actions   = ["kafka-cluster:DescribeTopic", "kafka-cluster:ReadData", "kafka-cluster:WriteData", "kafka-cluster:WriteDataIdempotently"]
    resources = ["${module.kafka.topic_arn_prefix}/*", module.kafka.arn]
  }
  statement {
    sid       = "ConsumerGroups"
    actions   = ["kafka-cluster:AlterGroup", "kafka-cluster:DescribeGroup"]
    resources = ["${module.kafka.group_arn_prefix}/*"]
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
  policies = {
    kafka     = data.aws_iam_policy_document.kafka.json
    flags     = data.aws_iam_policy_document.flags.json
    media     = data.aws_iam_policy_document.bucket["media"].json
    files     = data.aws_iam_policy_document.bucket["files"].json
    ai        = data.aws_iam_policy_document.ai.json
    telemetry = data.aws_iam_policy_document.telemetry.json
  }
}

# --- AI models ---------------------------------------------------------------

locals {
  # "eu.anthropic.model" is a profile that uses several regions of one area; the model
  # itself is "anthropic.model".
  ai_profile_prefixes = ["eu.", "us.", "au.", "apac.", "global."]
  ai_models = {
    for key, model in var.ai_models : key => {
      id = model.model_id
      base = one(concat(
        [for prefix in local.ai_profile_prefixes : trimprefix(model.model_id, prefix) if startswith(model.model_id, prefix)],
        anytrue([for prefix in local.ai_profile_prefixes : startswith(model.model_id, prefix)]) ? [] : [model.model_id],
      ))
      is_profile = anytrue([for prefix in local.ai_profile_prefixes : startswith(model.model_id, prefix)])
    }
  }
}

data "aws_iam_policy_document" "ai" {
  statement {
    sid     = "InvokeTheTwoModels"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = flatten([
      for model in values(local.ai_models) : concat(
        model.is_profile ? ["arn:aws:bedrock:${var.region}:${local.account_id}:inference-profile/${model.id}"] : [],
        ["arn:aws:bedrock:*::foundation-model/${model.base}", "arn:aws:bedrock:::foundation-model/${model.base}"],
      )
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
}
