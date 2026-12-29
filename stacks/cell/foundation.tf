# Names, keys, network, certificates, VPN.
data "aws_caller_identity" "current" {}

locals {
  prefix          = "${var.common.project}-${var.cell}"
  base_domain     = "${var.cell}.${var.common.domain}"
  internal_domain = "internal.${local.base_domain}"
  account_id      = data.aws_caller_identity.current.account_id
  shared_id       = var.common.account_ids["shared"]
  backup_id       = var.common.account_ids["backup"]
  registry        = "${local.shared_id}.dkr.ecr.${var.region}.amazonaws.com/${var.common.project}"
  images          = { for name, digest in var.images : name => "${local.registry}/${name}@${digest}" }
  topics          = module.observability.topic_arns
  network_cidr    = var.networks[var.account].servers
  allowed_domains = sort(distinct(flatten([
    values(var.allowed_domains.everywhere),
    values(lookup(var.allowed_domains.only, var.account, {})),
  ])))
}

module "key" {
  source = "../../modules/kms"
  for_each = {
    data    = { text = "Databases, disks, Kafka, media", services = [], logs = false, readers = [local.backup_id] }
    secrets = { text = "Secrets", services = [], logs = false, readers = [] }
    logs    = { text = "Log groups", services = [], logs = true, readers = [] }
    alarms = {
      text     = "Alarm topics"
      services = ["cloudwatch.amazonaws.com", "events.amazonaws.com", "aps.amazonaws.com", "sns.amazonaws.com"]
      logs     = false, readers = []
    }
  }
  name                  = "${local.prefix}-${each.key}"
  description           = "${local.prefix}: ${each.value.text}"
  service_principals    = each.value.services
  allow_cloudwatch_logs = each.value.logs
  reader_account_ids    = each.value.readers
  cloudfront_distribution_arns = (
    each.key == "data" ? ["arn:aws:cloudfront::${local.account_id}:distribution/*"] : []
  )
}

module "network" {
  source = "../../modules/network"

  name                   = local.prefix
  cidr                   = local.network_cidr
  nat_gateway_per_zone   = var.network.nat_gateway_per_zone
  endpoint_zones         = var.network.endpoint_zones
  internal_domain        = local.base_domain
  block_unlisted_domains = var.network.block_unlisted_domains
  log_retention_days     = var.log_retention_days
  logs_kms_key_arn       = module.key["logs"].arn

  allowed_egress_domains = concat(local.allowed_domains, [for location in values(local.other_locations) : location.host])
  organization_id        = var.common.organization_id
  dynamodb_tables        = ["arn:aws:dynamodb:${var.region}:${local.shared_id}:table/${var.common.project}-customer-directory"]
  # The first list is needed everywhere: emergency access and secrets are permitted only
  # through these private ways. The others may use the NAT gateway outside production.
  interface_endpoints = concat(
    ["ec2messages", "ecs", "secretsmanager", "ssm", "ssmmessages"],
    var.network.all_private_endpoints ? [
      "acm-pca", "appconfigdata", "aps-workspaces", "bedrock-runtime", "ecr.api", "ecr.dkr",
      "kms", "logs", "monitoring", "sts", "xray",
    ] : [],
  )
}

# --- Names and certificates --------------------------------------------------

data "aws_route53_zone" "public" {
  provider = aws.dns
  name     = var.common.domain
}

resource "aws_route53_zone" "internal" {
  name    = local.internal_domain
  comment = "Internal names, resolved only inside the network and on the VPN"
  vpc {
    vpc_id = module.network.vpc_id
  }
}

resource "aws_acm_certificate" "regional" {
  domain_name               = local.base_domain
  subject_alternative_names = ["*.${local.base_domain}", "*.${local.internal_domain}"]
  validation_method         = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "edge" {
  region                    = "us-east-1"
  domain_name               = local.base_domain
  subject_alternative_names = ["*.${local.base_domain}"]
  validation_method         = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

# Both certificates use the same validation names per account. The keys are fixed, because
# they must be known before the certificates exist.
locals {
  validation_domains = toset([local.base_domain, "*.${local.internal_domain}"])
  validation_options = { for option in aws_acm_certificate.regional.domain_validation_options : option.domain_name => option }
}

resource "aws_route53_record" "validation" {
  provider        = aws.dns
  for_each        = local.validation_domains
  zone_id         = data.aws_route53_zone.public.zone_id
  name            = local.validation_options[each.key].resource_record_name
  type            = local.validation_options[each.key].resource_record_type
  records         = [local.validation_options[each.key].resource_record_value]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "regional" {
  certificate_arn         = aws_acm_certificate.regional.arn
  validation_record_fqdns = [for record in aws_route53_record.validation : record.fqdn]
}

resource "aws_acm_certificate_validation" "edge" {
  region                  = "us-east-1"
  certificate_arn         = aws_acm_certificate.edge.arn
  validation_record_fqdns = [aws_route53_record.validation[local.base_domain].fqdn]
}

# --- Own certificate authority for connections between services --------------

resource "aws_acmpca_certificate_authority" "this" {
  type                            = "ROOT"
  usage_mode                      = "SHORT_LIVED_CERTIFICATE"
  permanent_deletion_time_in_days = 7
  certificate_authority_configuration {
    key_algorithm     = "RSA_2048"
    signing_algorithm = "SHA256WITHRSA"
    subject {
      common_name  = local.internal_domain
      organization = var.common.project
    }
  }
  tags = { AmazonECSManaged = "true" }
}

resource "aws_acmpca_certificate" "root" {
  certificate_authority_arn   = aws_acmpca_certificate_authority.this.arn
  certificate_signing_request = aws_acmpca_certificate_authority.this.certificate_signing_request
  signing_algorithm           = "SHA256WITHRSA"
  template_arn                = "arn:aws:acm-pca:::template/RootCACertificate/V1"
  validity {
    type  = "YEARS"
    value = 10
  }
}

resource "aws_acmpca_certificate_authority_certificate" "this" {
  certificate_authority_arn = aws_acmpca_certificate_authority.this.arn
  certificate               = aws_acmpca_certificate.root.certificate
  certificate_chain         = aws_acmpca_certificate.root.certificate_chain
}

# --- VPN ---------------------------------------------------------------------

module "vpn" {
  source = "../../modules/vpn"

  name                   = local.prefix
  vpc_id                 = module.network.vpc_id
  vpc_cidr               = local.network_cidr
  subnet_ids             = module.network.subnet_ids["access"]
  zones                  = var.vpn.zones
  client_cidr            = var.networks[var.account].vpn_clients
  dns_server             = module.network.dns_server
  server_certificate_arn = aws_acm_certificate_validation.regional.certificate_arn
  saml_metadata_xml      = file("${path.root}/../../config/vpn-login/${var.account}.xml")
  tier_cidrs             = module.network.tier_cidrs
  groups = {
    for group, tiers in var.vpn.group_tiers : group => {
      group_id = var.common.identity_groups[group]
      tiers    = tiers
    }
  }
  alarm_topic_arn    = local.topics["critical"]
  log_retention_days = var.log_retention_days
  logs_kms_key_arn   = module.key["logs"].arn
}
