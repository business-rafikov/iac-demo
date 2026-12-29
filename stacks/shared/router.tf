# Leads each visitor to the nearest cell by country. Runs in all CloudFront locations and
# knows no personal data: it answers with a redirect and never calls a server.
locals {
  router_hosts = {
    apex = var.common.domain
    www  = "www.${var.common.domain}"
    api  = "api.${var.common.domain}"
  }
  default_cell  = contains(var.locations.open, var.default_cell) ? var.default_cell : var.locations.open[0]
  catalog_owner = contains(var.locations.open, var.catalog_owner) ? var.catalog_owner : var.locations.open[0]
  reports_cell  = contains(var.locations.open, var.reports_cell) ? var.reports_cell : var.locations.open[0]
  # The same rules as served() in scripts/locations.py. Closed cells keep their names in DNS and
  # their copies of images: they stay reachable directly until they are removed.
  countries = merge([for cell, config in var.cells : {
    for country in config.countries : country =>
    lookup(var.locations.still_served_by, country, contains(var.locations.open, cell) ? cell : local.default_cell)
  }]...)
}

resource "aws_cloudfront_function" "router" {
  name    = "${var.common.project}-router"
  comment = "Country to cell"
  runtime = "cloudfront-js-2.0"
  publish = true
  code = templatefile("${path.module}/templates/router.js.tftpl", {
    countries    = jsonencode(local.countries)
    default_cell = local.default_cell
    domain       = var.common.domain
  })
}

resource "aws_acm_certificate" "router" {
  region                    = "us-east-1"
  domain_name               = var.common.domain
  subject_alternative_names = [local.router_hosts.www, local.router_hosts.api]
  validation_method         = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

locals {
  router_validation = { for option in aws_acm_certificate.router.domain_validation_options : option.domain_name => option }
}

resource "aws_route53_record" "router_validation" {
  for_each = toset(values(local.router_hosts))
  zone_id  = aws_route53_zone.this.zone_id
  name     = local.router_validation[each.key].resource_record_name
  type     = local.router_validation[each.key].resource_record_type
  records  = [local.router_validation[each.key].resource_record_value]
  ttl      = 300
}

resource "aws_acm_certificate_validation" "router" {
  region                  = "us-east-1"
  certificate_arn         = aws_acm_certificate.router.arn
  validation_record_fqdns = [for record in aws_route53_record.router_validation : record.fqdn]
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

# The function needs the country of the visitor.
resource "aws_cloudfront_origin_request_policy" "router" {
  name = "${var.common.project}-router"
  cookies_config {
    cookie_behavior = "none"
  }
  headers_config {
    header_behavior = "whitelist"
    headers {
      items = ["CloudFront-Viewer-Country"]
    }
  }
  query_strings_config {
    query_string_behavior = "none"
  }
}

resource "aws_cloudfront_distribution" "router" {
  comment         = "${var.common.project} router"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_All"
  aliases         = values(local.router_hosts)
  web_acl_id      = aws_wafv2_web_acl.router.arn

  # Required by CloudFront, never called: the function answers every request.
  origin {
    origin_id   = "unused"
    domain_name = "${local.default_cell}.${var.common.domain}"
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id         = "unused"
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = aws_cloudfront_origin_request_policy.router.id
    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.router.arn
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.router.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

resource "aws_wafv2_web_acl" "router" {
  region = "us-east-1"
  name   = "${var.common.project}-router"
  scope  = "CLOUDFRONT"
  default_action {
    allow {}
  }
  rule {
    name     = "rate-all"
    priority = 10
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit                 = 1000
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
  rule {
    name     = "bad-inputs"
    priority = 20
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      sampled_requests_enabled   = true
      metric_name                = "bad-inputs"
    }
  }
  visibility_config {
    cloudwatch_metrics_enabled = true
    sampled_requests_enabled   = true
    metric_name                = "router"
  }
}

resource "aws_route53_record" "router" {
  for_each = merge([
    for name, host in local.router_hosts : { "${name}-A" = { host = host, type = "A" }, "${name}-AAAA" = { host = host, type = "AAAA" } }
  ]...)
  zone_id = aws_route53_zone.this.zone_id
  name    = each.value.host
  type    = each.value.type
  alias {
    name                   = aws_cloudfront_distribution.router.domain_name
    zone_id                = aws_cloudfront_distribution.router.hosted_zone_id
    evaluate_target_health = false
  }
}
