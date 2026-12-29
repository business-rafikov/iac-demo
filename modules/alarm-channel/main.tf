# Forwards alarms from SNS topics to one outside service. Each channel has its own function,
# role and secret: a failure of one does not stop the other or the e-mails.
locals {
  name = "${var.name}-alarms-${var.channel}"
}

# Filled by a person after the first deployment: claude/monitoring.md, section Channels.
resource "aws_secretsmanager_secret" "this" {
  name        = "${var.name}/alarms/${var.channel}"
  description = var.channel == "telegram" ? "Token of the Telegram bot" : "Integration key of the on-call service"
  kms_key_id  = var.secrets_kms_key_arn
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "this" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.this.arn]
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = [var.secrets_kms_key_arn]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.this.arn}:*"]
  }
}

resource "aws_iam_role" "this" {
  name               = local.name
  description        = "Forwards alarms to ${var.channel}"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy" "this" {
  name   = "forward"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.this.json
}

# function.zip is packed by scripts/build_functions.py, which scripts/tf.sh starts.
resource "aws_lambda_function" "this" {
  function_name    = local.name
  description      = "Forwards alarms to ${var.channel}"
  role             = aws_iam_role.this.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "forward.handler"
  filename         = "${path.module}/function.zip"
  source_code_hash = filebase64sha256("${path.module}/function.zip")
  timeout          = 20
  memory_size      = 256

  environment {
    variables = {
      CHANNEL        = var.channel
      LABELS         = jsonencode({ for topic in var.topics : topic.arn => coalesce(topic.label, var.label) })
      LEVELS         = jsonencode({ for topic in var.topics : topic.arn => topic.level })
      SECRET_ID      = aws_secretsmanager_secret.this.arn
      CHAT_ID        = var.chat_id
      SERVICE_URL    = var.service_url
      REPOSITORY_URL = var.repository_url
    }
  }
  depends_on = [aws_cloudwatch_log_group.this, aws_iam_role_policy.this]
}

resource "aws_lambda_permission" "sns" {
  for_each      = var.topics
  statement_id  = "sns-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = each.value.arn
}

resource "aws_sns_topic_subscription" "this" {
  for_each   = var.topics
  region     = each.value.region
  topic_arn  = each.value.arn
  protocol   = "lambda"
  endpoint   = aws_lambda_function.this.arn
  depends_on = [aws_lambda_permission.sns]
}

# Lambda tries three times; every failed try counts here.
resource "aws_cloudwatch_metric_alarm" "failed" {
  alarm_name          = "${local.name}-failed"
  alarm_description   = "Alarms do not reach ${var.channel}. Runbook: claude/runbooks.md#monitoring"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = aws_lambda_function.this.function_name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.failure_topic_arn]
}
