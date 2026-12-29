# The two AI models that the helpdesk uses and the evaluation service compares. Names are those
# of Amazon Bedrock without the area. After a change: scripts/check-models.sh <account>.
ai = {
  models = {
    a = "anthropic.claude-sonnet-4-6"
    b = "anthropic.claude-haiku-4-5-20251001-v1:0"
  }

  # Other models in single environments, to try them first. Example: development = { a = "..." }
  only = {}

  # Where questions of customers may be processed. "global" means anywhere in the world and is
  # refused in production.
  areas = {
    production-eu = "eu"
    production-us = "us"
    production-au = "au"
    development   = "global"
    testing       = "eu"
  }

  # Tokens per hour for each model. An alarm is raised at 80 %; nothing is stopped.
  hourly_token_limits = {
    production = { a = 5000000, b = 10000000 }
    other      = { a = 500000, b = 1000000 }
  }
}
