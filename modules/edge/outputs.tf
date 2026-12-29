output "hosts" {
  description = "Public names: purpose, host, CloudFront address."
  value = merge(
    { website = { host = local.hosts.website, target = aws_cloudfront_distribution.website.domain_name, zone_id = aws_cloudfront_distribution.website.hosted_zone_id } },
    { for name, distribution in aws_cloudfront_distribution.service : name => { host = local.hosts[name], target = distribution.domain_name, zone_id = distribution.hosted_zone_id } },
  )
}
output "distribution_ids" {
  description = "Distributions for alarms and invalidations."
  value = merge(
    { website = aws_cloudfront_distribution.website.id },
    { for name, distribution in aws_cloudfront_distribution.service : name => distribution.id },
  )
}
output "website_distribution_arn" {
  description = "Permitted reader of the media bucket."
  value       = aws_cloudfront_distribution.website.arn
}
output "web_acl_name" {
  description = "Name of the firewall for alarms."
  value       = aws_wafv2_web_acl.this.name
}

output "shared_policies" {
  description = "What the application receives for answers shared between visitors, for tests."
  value = {
    shared = {
      cookies = one(aws_cloudfront_origin_request_policy.shared.cookies_config).cookie_behavior
      headers = one(one(aws_cloudfront_origin_request_policy.shared.headers_config).headers).items
    }
  }
}
