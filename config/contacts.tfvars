# All receivers of alarms and all e-mail addresses, used by every stack. This is the only place.
# Keys and tokens do not belong here: claude/monitoring.md, section Channels.
contacts = {
  addresses = {
    operations = "operations@example.com"
    on-call    = "on-call@example.com"
    finance    = "finance@example.com"
    business   = "business@example.com"
    security   = "security@example.com"
  }

  # Who receives which alarms: keys of addresses.
  alarms = {
    critical = ["on-call", "operations"]
    warning  = ["operations"]
    business = ["operations", "business"]
    cost     = ["operations", "finance"]
    security = ["security", "operations"]
  }

  # Messenger, in addition to e-mail: critical, warning, business and security alarms.
  # Numbers of the two groups. Without Telegram: telegram = null
  telegram = {
    chats = {
      production = "-1000000000001"
      other      = "-1000000000002" # development and testing
    }
  }

  # On-call service (PagerDuty): only critical alarms of production and critical security findings.
  # Accounts in the EU region of PagerDuty use https://events.eu.pagerduty.com/v2/enqueue
  # Without the service: on_call = null
  on_call = { url = "https://events.pagerduty.com/v2/enqueue" }

  # Each AWS account needs an address of its own; %s becomes the name of the account.
  aws_accounts = "aws+%s@example.com"
}
