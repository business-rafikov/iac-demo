# Public entry of one cell: CloudFront in front of a load balancer without public address.
# Three distributions (website, mobile API, webhooks) share one firewall.
locals {
  us_east_1 = "us-east-1" # CloudFront reads certificates and firewalls only from there
  hosts = {
    website  = var.base_domain
    api      = "api.${var.base_domain}"
    webhooks = "hooks.${var.base_domain}"
  }
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "s3" {
  name = "Managed-CORS-S3Origin"
}

# --- Origins -----------------------------------------------------------------

resource "aws_cloudfront_vpc_origin" "this" {
  vpc_origin_endpoint_config {
    name                   = var.name
    arn                    = var.load_balancer_arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "https-only"
    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }
}

resource "aws_cloudfront_origin_access_control" "media" {
  name                              = "${var.name}-media"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# --- What is cached ----------------------------------------------------------

# Files with a fingerprint or version in the name, images and video.
resource "aws_cloudfront_cache_policy" "static" {
  name        = "${var.name}-static"
  min_ttl     = 0
  default_ttl = 604800
  max_ttl     = 31536000
  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true
    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      header_behavior = "none"
    }
    query_strings_config {
      query_string_behavior = "whitelist"
      query_strings {
        items = ["ver", "w", "h", "format"]
      }
    }
  }
}

# Pages: only what the application marks as cacheable (Cache-Control: s-maxage). The key
# contains country and login cookies, so personal pages are never shared.
resource "aws_cloudfront_cache_policy" "pages" {
  name        = "${var.name}-pages"
  min_ttl     = 0
  default_ttl = 0
  max_ttl     = 86400
  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true
    cookies_config {
      cookie_behavior = "whitelist"
      cookies {
        items = ["wordpress_logged_in_*", "wp-postpass_*", "woocommerce_*", "wp_woocommerce_session_*"]
      }
    }
    headers_config {
      header_behavior = "whitelist"
      headers {
        items = ["Host", "CloudFront-Viewer-Country"]
      }
    }
    query_strings_config {
      query_string_behavior = "all"
    }
  }
}

# Public catalog of the mobile API.
resource "aws_cloudfront_cache_policy" "catalog" {
  name        = "${var.name}-catalog"
  min_ttl     = 0
  default_ttl = 60
  max_ttl     = 3600
  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true
    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      header_behavior = "whitelist"
      headers {
        items = ["Host", "Accept-Language", "CloudFront-Viewer-Country"]
      }
    }
    query_strings_config {
      query_string_behavior = "all"
    }
  }
}

# The application receives everything of the request plus the country of the visitor.
resource "aws_cloudfront_origin_request_policy" "application" {
  name = "${var.name}-application"
  cookies_config {
    cookie_behavior = "all"
  }
  headers_config {
    header_behavior = "allViewerAndWhitelistCloudFront"
    headers {
      items = ["CloudFront-Viewer-Country", "CloudFront-Viewer-Address"]
    }
  }
  query_strings_config {
    query_string_behavior = "all"
  }
}

# For answers that are shared between visitors the application gets nothing else than what
# separates them in the cache. Without cookies and login it cannot answer personally by mistake.
resource "aws_cloudfront_origin_request_policy" "shared" {
  name = "${var.name}-shared"
  cookies_config {
    cookie_behavior = "none"
  }
  headers_config {
    header_behavior = "whitelist"
    headers {
      items = ["Host"] # the load balancer needs it
    }
  }
  query_strings_config {
    query_string_behavior = "none"
  }
}

resource "aws_cloudfront_response_headers_policy" "security" {
  name = "${var.name}-security"
  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      preload                    = false
      override                   = true
    }
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = false
    }
  }
  remove_headers_config {
    items {
      header = "X-Powered-By"
    }
    items {
      header = "Server"
    }
  }
}

# --- Website -----------------------------------------------------------------

locals {
  website_behaviors = {
    "/media/*"       = { origin = "media", shared = true, cache = aws_cloudfront_cache_policy.static.id, methods = ["GET", "HEAD", "OPTIONS"] }
    "/wp-content/*"  = { origin = "application", shared = true, cache = aws_cloudfront_cache_policy.static.id, methods = ["GET", "HEAD", "OPTIONS"] }
    "/wp-includes/*" = { origin = "application", shared = true, cache = aws_cloudfront_cache_policy.static.id, methods = ["GET", "HEAD", "OPTIONS"] }
    "/checkout*"     = { origin = "application", shared = false, cache = data.aws_cloudfront_cache_policy.disabled.id, methods = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"] }
    "/cart*"         = { origin = "application", shared = false, cache = data.aws_cloudfront_cache_policy.disabled.id, methods = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"] }
    "/my-account*"   = { origin = "application", shared = false, cache = data.aws_cloudfront_cache_policy.disabled.id, methods = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"] }
    "/wp-json/*"     = { origin = "application", shared = false, cache = data.aws_cloudfront_cache_policy.disabled.id, methods = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"] }
  }
  all_methods = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
}

resource "aws_cloudfront_distribution" "website" {
  comment         = "${var.name} website"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = var.price_class
  aliases         = [local.hosts.website]
  web_acl_id      = aws_wafv2_web_acl.this.arn

  origin {
    origin_id   = "application"
    domain_name = var.load_balancer_dns_name
    vpc_origin_config {
      vpc_origin_id            = aws_cloudfront_vpc_origin.this.id
      origin_read_timeout      = 30
      origin_keepalive_timeout = 60
    }
    origin_shield {
      enabled              = var.origin_shield
      origin_shield_region = var.region
    }
  }

  origin {
    origin_id                = "media"
    domain_name              = var.media_bucket_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.media.id
    origin_shield {
      enabled              = var.origin_shield
      origin_shield_region = var.region
    }
  }

  default_cache_behavior {
    target_origin_id           = "application"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = local.all_methods
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = aws_cloudfront_cache_policy.pages.id
    origin_request_policy_id   = aws_cloudfront_origin_request_policy.application.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
  }

  dynamic "ordered_cache_behavior" {
    for_each = local.website_behaviors
    iterator = behavior
    content {
      path_pattern           = behavior.key
      target_origin_id       = behavior.value.origin
      viewer_protocol_policy = "redirect-to-https"
      allowed_methods        = behavior.value.methods
      cached_methods         = ["GET", "HEAD"]
      compress               = true
      cache_policy_id        = behavior.value.cache
      origin_request_policy_id = (
        behavior.value.origin == "media" ? data.aws_cloudfront_origin_request_policy.s3.id :
        behavior.value.shared ? aws_cloudfront_origin_request_policy.shared.id :
        aws_cloudfront_origin_request_policy.application.id
      )
      response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = var.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# --- Mobile API and webhooks -------------------------------------------------

resource "aws_cloudfront_distribution" "service" {
  for_each = { for name, host in local.hosts : name => host if name != "website" }

  comment         = "${var.name} ${each.key}"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = var.price_class
  aliases         = [each.value]
  web_acl_id      = aws_wafv2_web_acl.this.arn

  origin {
    origin_id   = "application"
    domain_name = var.load_balancer_dns_name
    vpc_origin_config {
      vpc_origin_id            = aws_cloudfront_vpc_origin.this.id
      origin_read_timeout      = 30
      origin_keepalive_timeout = 60
    }
  }

  default_cache_behavior {
    target_origin_id           = "application"
    viewer_protocol_policy     = "https-only"
    allowed_methods            = local.all_methods
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id   = aws_cloudfront_origin_request_policy.application.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
  }

  dynamic "ordered_cache_behavior" {
    for_each = each.key == "api" ? ["/v1/catalog/*"] : []
    content {
      path_pattern               = ordered_cache_behavior.value
      target_origin_id           = "application"
      viewer_protocol_policy     = "https-only"
      allowed_methods            = ["GET", "HEAD", "OPTIONS"]
      cached_methods             = ["GET", "HEAD"]
      compress                   = true
      cache_policy_id            = aws_cloudfront_cache_policy.catalog.id
      origin_request_policy_id   = aws_cloudfront_origin_request_policy.shared.id
      response_headers_policy_id = aws_cloudfront_response_headers_policy.security.id
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = var.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# Additional metrics: cache hit ratio and latency of the origin.
resource "aws_cloudfront_monitoring_subscription" "this" {
  for_each = merge(
    { website = aws_cloudfront_distribution.website.id },
    { for name, distribution in aws_cloudfront_distribution.service : name => distribution.id },
  )
  distribution_id = each.value
  monitoring_subscription {
    realtime_metrics_subscription_config {
      realtime_metrics_subscription_status = "Enabled"
    }
  }
}
