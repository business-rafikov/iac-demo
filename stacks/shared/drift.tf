# Alarm of the nightly comparison of AWS with the code (.github/workflows/drift.yml). One
# message for all accounts; it names those that differ. Read during working hours.
resource "aws_sns_topic" "drift" {
  name              = "${local.prefix}-drift"
  display_name      = "ALL ACCOUNTS drift alarm" # sender of the e-mails
  kms_master_key_id = aws_kms_key.alarms[var.region].arn
}

resource "aws_sns_topic_subscription" "drift" {
  for_each  = toset(local.receivers.warning)
  topic_arn = aws_sns_topic.drift.arn
  protocol  = startswith(each.key, "https://") ? "https" : "email"
  endpoint  = each.key
}
