# Switches for features, by country. A release puts code into production; a flag turns it on.
resource "aws_appconfig_application" "this" {
  name        = var.name
  description = "Feature flags"
}

resource "aws_appconfig_environment" "this" {
  application_id = aws_appconfig_application.this.id
  name           = var.environment
  description    = "Flags of this cell"

  # A new set of flags is taken back automatically if customers see errors.
  dynamic "monitor" {
    for_each = var.rollback_alarm_arns
    content {
      alarm_arn      = monitor.value
      alarm_role_arn = aws_iam_role.monitor.arn
    }
  }
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["appconfig.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "monitor" {
  statement {
    actions   = ["cloudwatch:DescribeAlarms"]
    resources = ["*"]
  }
}

resource "aws_iam_role" "monitor" {
  name               = "${var.name}-flags-monitor"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy" "monitor" {
  name   = "read-alarms"
  role   = aws_iam_role.monitor.id
  policy = data.aws_iam_policy_document.monitor.json
}

resource "aws_appconfig_configuration_profile" "this" {
  application_id = aws_appconfig_application.this.id
  name           = "features"
  location_uri   = "hosted"
  type           = "AWS.AppConfig.FeatureFlags"
}

resource "aws_appconfig_hosted_configuration_version" "this" {
  application_id           = aws_appconfig_application.this.id
  configuration_profile_id = aws_appconfig_configuration_profile.this.configuration_profile_id
  content_type             = "application/json"
  content = jsonencode({
    version = "1"
    flags = {
      for name, flag in var.flags : name => {
        name        = name
        description = "${flag.description} Owner: ${flag.owner}. Remove by: ${flag.remove_by}."
        attributes = {
          countries = { constraints = { type = "string[]" } }
          percent   = { constraints = { type = "number", minimum = 0, maximum = 100 } }
        }
      }
    }
    values = {
      for name, flag in var.flags : name => {
        enabled   = flag.enabled
        countries = flag.countries
        percent   = flag.percent
      }
    }
  })

  lifecycle {
    # Old sets of flags are kept: a change that is taken back returns to one of them.
    destroy               = false
    create_before_destroy = true
  }
}

resource "aws_appconfig_deployment_strategy" "this" {
  name                           = var.name
  deployment_duration_in_minutes = var.rollout_minutes
  growth_type                    = "LINEAR"
  growth_factor                  = 20
  final_bake_time_in_minutes     = var.rollout_minutes == 0 ? 0 : 10
  replicate_to                   = "NONE"
}

resource "aws_appconfig_deployment" "this" {
  application_id           = aws_appconfig_application.this.id
  environment_id           = aws_appconfig_environment.this.environment_id
  configuration_profile_id = aws_appconfig_configuration_profile.this.configuration_profile_id
  configuration_version    = aws_appconfig_hosted_configuration_version.this.version_number
  deployment_strategy_id   = aws_appconfig_deployment_strategy.this.id
}
