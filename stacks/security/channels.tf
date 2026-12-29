# Findings in Telegram; the on-call service receives only findings of critical severity.
module "alarm_channel" {
  source = "../../modules/alarm-channel"
  for_each = toset(concat(
    var.contacts.telegram == null ? [] : ["telegram"],
    var.contacts.on_call == null ? [] : ["on-call"],
  ))

  name                = "${var.common.project}-security"
  channel             = each.key
  label               = "ALL ACCOUNTS"
  topics              = { security = { arn = aws_sns_topic.this.arn, region = var.region, level = "security" } }
  chat_id             = try(var.contacts.telegram.chats.production, "")
  service_url         = try(var.contacts.on_call.url, "")
  repository_url      = "https://github.com/${var.common.github.owner}/${var.common.github.repository}"
  failure_topic_arn   = aws_sns_topic.this.arn
  secrets_kms_key_arn = module.key.arn
  logs_kms_key_arn    = module.key.arn
  log_retention_days  = 365
}
