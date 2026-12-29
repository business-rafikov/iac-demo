# Firewall of the public entry, in the order of evaluation.
resource "aws_wafv2_ip_set" "preview" {
  for_each           = var.public_access ? {} : { IPV4 = [for cidr in var.preview_cidrs : cidr if !strcontains(cidr, ":")], IPV6 = [for cidr in var.preview_cidrs : cidr if strcontains(cidr, ":")] }
  region             = local.us_east_1
  name               = "${var.name}-preview-${lower(each.key)}"
  scope              = "CLOUDFRONT"
  ip_address_version = each.key
  addresses          = each.value
}

resource "aws_wafv2_ip_set" "webhook_sources" {
  count              = length(var.webhook_source_cidrs) > 0 ? 1 : 0
  region             = local.us_east_1
  name               = "${var.name}-webhook-sources"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = var.webhook_source_cidrs
}

locals {
  managed_rules = {
    AWSManagedRulesAmazonIpReputationList = { priority = 40, count = [] }
    AWSManagedRulesKnownBadInputsRuleSet  = { priority = 41, count = [] }
    # Uploads and long texts exceed the size limit of this rule; it only counts.
    AWSManagedRulesCommonRuleSet    = { priority = 42, count = ["SizeRestrictions_BODY"] }
    AWSManagedRulesSQLiRuleSet      = { priority = 43, count = [] }
    AWSManagedRulesPHPRuleSet       = { priority = 44, count = [] }
    AWSManagedRulesWordPressRuleSet = { priority = 45, count = [] }
  }
}

resource "aws_wafv2_web_acl" "this" {
  region = local.us_east_1
  name   = var.name
  scope  = "CLOUDFRONT"

  default_action {
    dynamic "allow" {
      for_each = var.public_access ? [1] : []
      content {}
    }
    # Development and testing are not public: only webhooks of test accounts and named addresses.
    dynamic "block" {
      for_each = var.public_access ? [] : [1]
      content {}
    }
  }

  # Internal UIs exist only behind the VPN. admin-ajax.php is used by public pages.
  rule {
    name     = "internal-pages"
    priority = 10
    action {
      block {}
    }
    statement {
      or_statement {
        statement {
          and_statement {
            statement {
              byte_match_statement {
                search_string         = "/wp-admin"
                positional_constraint = "STARTS_WITH"
                field_to_match {
                  uri_path {}
                }
                text_transformation {
                  priority = 0
                  type     = "URL_DECODE"
                }
                text_transformation {
                  priority = 1
                  type     = "NORMALIZE_PATH"
                }
                text_transformation {
                  priority = 2
                  type     = "LOWERCASE"
                }
              }
            }
            statement {
              not_statement {
                statement {
                  byte_match_statement {
                    search_string         = "/wp-admin/admin-ajax.php"
                    positional_constraint = "EXACTLY"
                    field_to_match {
                      uri_path {}
                    }
                    text_transformation {
                      priority = 0
                      type     = "NONE"
                    }
                  }
                }
              }
            }
          }
        }
        dynamic "statement" {
          for_each = ["/wp-login.php", "/xmlrpc.php"]
          content {
            byte_match_statement {
              search_string         = statement.value
              positional_constraint = "CONTAINS"
              field_to_match {
                uri_path {}
              }
              text_transformation {
                priority = 0
                type     = "URL_DECODE"
              }
              text_transformation {
                priority = 1
                type     = "LOWERCASE"
              }
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      sampled_requests_enabled   = true
      metric_name                = "internal-pages"
    }
  }

  # The webhook host offers nothing but webhooks.
  rule {
    name     = "webhook-paths"
    priority = 11
    action {
      block {}
    }
    statement {
      and_statement {
        statement {
          byte_match_statement {
            search_string         = local.hosts.webhooks
            positional_constraint = "EXACTLY"
            field_to_match {
              single_header {
                name = "host"
              }
            }
            text_transformation {
              priority = 0
              type     = "LOWERCASE"
            }
          }
        }
        statement {
          not_statement {
            statement {
              byte_match_statement {
                search_string         = "/webhooks/"
                positional_constraint = "STARTS_WITH"
                field_to_match {
                  uri_path {}
                }
                text_transformation {
                  priority = 0
                  type     = "NONE"
                }
              }
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      sampled_requests_enabled   = true
      metric_name                = "webhook-paths"
    }
  }

  # Optional: only known addresses of banks and payment gateways. The signature of each
  # message is checked by the application in any case.
  dynamic "rule" {
    for_each = aws_wafv2_ip_set.webhook_sources
    content {
      name     = "webhook-sources"
      priority = 12
      action {
        block {}
      }
      statement {
        and_statement {
          statement {
            byte_match_statement {
              search_string         = local.hosts.webhooks
              positional_constraint = "EXACTLY"
              field_to_match {
                single_header {
                  name = "host"
                }
              }
              text_transformation {
                priority = 0
                type     = "LOWERCASE"
              }
            }
          }
          statement {
            not_statement {
              statement {
                ip_set_reference_statement {
                  arn = rule.value.arn
                }
              }
            }
          }
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        sampled_requests_enabled   = true
        metric_name                = "webhook-sources"
      }
    }
  }

  # Limits per address: all requests, and lower ones for expensive or sensitive paths.
  rule {
    name     = "rate-all"
    priority = 20
    action {
      block {
        custom_response {
          response_code = 429
        }
      }
    }
    statement {
      rate_based_statement {
        limit                 = var.rate_limit
        evaluation_window_sec = 300
        aggregate_key_type    = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      sampled_requests_enabled   = true
      metric_name                = "rate-all"
    }
  }

  dynamic "rule" {
    for_each = { login = { path = "/login", priority = 21 }, checkout = { path = "/checkout", priority = 22 }, assistant = { path = "/assistant", priority = 23 } }
    content {
      name     = "rate-${rule.key}"
      priority = rule.value.priority
      action {
        block {
          custom_response {
            response_code = 429
          }
        }
      }
      statement {
        rate_based_statement {
          limit                 = var.sensitive_rate_limit
          evaluation_window_sec = 300
          aggregate_key_type    = "IP"
          scope_down_statement {
            byte_match_statement {
              search_string         = rule.value.path
              positional_constraint = "CONTAINS"
              field_to_match {
                uri_path {}
              }
              text_transformation {
                priority = 0
                type     = "LOWERCASE"
              }
            }
          }
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        sampled_requests_enabled   = true
        metric_name                = "rate-${rule.key}"
      }
    }
  }

  dynamic "rule" {
    for_each = local.managed_rules
    content {
      name     = rule.key
      priority = rule.value.priority
      override_action {
        none {}
      }
      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.key
          dynamic "rule_action_override" {
            for_each = rule.value.count
            content {
              name = rule_action_override.value
              action_to_use {
                count {}
              }
            }
          }
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        sampled_requests_enabled   = true
        metric_name                = rule.key
      }
    }
  }

  # Only without public access: what may pass although the default is to block.
  dynamic "rule" {
    for_each = aws_wafv2_ip_set.preview
    content {
      name     = "preview-${lower(rule.key)}"
      priority = rule.key == "IPV4" ? 60 : 61
      action {
        allow {}
      }
      statement {
        ip_set_reference_statement {
          arn = rule.value.arn
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        sampled_requests_enabled   = false
        metric_name                = "preview"
      }
    }
  }
  dynamic "rule" {
    for_each = var.public_access ? [] : [1]
    content {
      name     = "preview-webhooks"
      priority = 62
      action {
        allow {}
      }
      statement {
        byte_match_statement {
          search_string         = local.hosts.webhooks
          positional_constraint = "EXACTLY"
          field_to_match {
            single_header {
              name = "host"
            }
          }
          text_transformation {
            priority = 0
            type     = "LOWERCASE"
          }
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        sampled_requests_enabled   = true
        metric_name                = "preview-webhooks"
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    sampled_requests_enabled   = true
    metric_name                = var.name
  }
}

resource "aws_cloudwatch_log_group" "waf" {
  region            = local.us_east_1
  name              = "aws-waf-logs-${var.name}"
  retention_in_days = var.log_retention_days
}

# Only refused requests are kept, without login data.
resource "aws_wafv2_web_acl_logging_configuration" "this" {
  region                  = local.us_east_1
  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
  logging_filter {
    default_behavior = "DROP"
    filter {
      behavior    = "KEEP"
      requirement = "MEETS_ANY"
      condition {
        action_condition {
          action = "BLOCK"
        }
      }
    }
  }
}
