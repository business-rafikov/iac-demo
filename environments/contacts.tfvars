# All e-mail addresses of the infrastructure, used by every stack. This is the only place.
# An address can also be an https address of an on-call service, except "security".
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

  # Each AWS account needs an address of its own; %s becomes the name of the account.
  aws_accounts = "aws+%s@example.com"
}
