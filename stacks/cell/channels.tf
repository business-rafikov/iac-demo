# Alarms in Telegram and, only in production and only critical ones, at the on-call service.
locals {
  channels = merge(
    var.contacts.telegram == null ? {} : {
      telegram = { levels = ["critical", "warning", "business"], failure = "warning" }
    },
    var.contacts.on_call == null || var.environment != "production" ? {} : {
      on-call = { levels = ["critical"], failure = "critical" }
    },
  )
}

module "alarm_channel" {
  source   = "../../modules/alarm-channel"
  for_each = local.channels

  name                = local.prefix
  channel             = each.key
  label               = upper(var.account)
  topics              = { for key, topic in module.observability.channel_topics : key => topic if contains(each.value.levels, topic.level) }
  chat_id             = try(var.contacts.telegram.chats[var.environment == "production" ? "production" : "other"], "")
  service_url         = try(var.contacts.on_call.url, "")
  repository_url      = "https://github.com/${var.common.github.owner}/${var.common.github.repository}"
  failure_topic_arn   = local.topics[each.value.failure]
  secrets_kms_key_arn = module.key["secrets"].arn
  logs_kms_key_arn    = module.key["logs"].arn
  log_retention_days  = var.log_retention_days
}
