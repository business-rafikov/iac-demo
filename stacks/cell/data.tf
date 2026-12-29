# MariaDB, cache, Kafka, ClickHouse, files.
locals {
  service_names      = concat(local.wordpress_services, local.crm_services, ["mobile-api", "rag-agent", "evaluation", "logging", "otel-collector"])
  wordpress_services = ["wordpress-web", "wordpress-admin", "wordpress-webhooks"]
  crm_services       = ["crm-web", "crm-api", "crm-webhooks", "crm-worker", "crm-scheduler", "crm-jobs", "crm-locations"]
  app_rights         = "SELECT, INSERT, UPDATE, DELETE, CREATE TEMPORARY TABLES, EXECUTE"
  migration_rights   = "SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES, TRIGGER, CREATE VIEW, SHOW VIEW, CREATE ROUTINE, ALTER ROUTINE, EXECUTE, LOCK TABLES"

  # Who may connect to which database, and with which user and rights.
  databases = merge({
    crm = {
      clients = concat(local.crm_services, ["rag-agent"])
      users = {
        crm_app     = { schema = "crm", grants = ["${local.app_rights} ON `crm`.*"] }
        crm_migrate = { schema = "crm", grants = ["${local.migration_rights} ON `crm`.*"] }
        # Answers to other locations: read only.
        crm_locations = { schema = "crm", grants = ["SELECT ON `crm`.*"] }
        # RAG reads CRM data from the replica ...
        rag_reader = { schema = "crm", grants = ["SELECT ON `crm`.*"], use_replica = true }
        # ... and keeps its search index (MariaDB Vector) in a schema of its own.
        rag_index = { schema = "rag", grants = ["${local.migration_rights} ON `rag`.*"] }
      }
    }
    wordpress = {
      clients = local.wordpress_services
      users = {
        wordpress_app     = { schema = "wordpress", grants = ["${local.app_rights} ON `wordpress`.*"] }
        wordpress_migrate = { schema = "wordpress", grants = ["${local.migration_rights} ON `wordpress`.*"] }
      }
    }
    evaluation = {
      # The evaluation UI is a module of the CRM and reads this database directly.
      clients = ["evaluation", "crm-web"]
      users = {
        evaluation_app     = { schema = "evaluation", grants = ["${local.app_rights} ON `evaluation`.*"] }
        evaluation_migrate = { schema = "evaluation", grants = ["${local.migration_rights} ON `evaluation`.*"] }
        evaluation_ui      = { schema = "evaluation", grants = ["SELECT, INSERT, UPDATE ON `evaluation`.*"] }
      }
    }
    }, local.has_reports ? {
    # Totals of all locations for the central office, on a server of its own.
    reports = {
      clients = ["crm-web", "crm-jobs"]
      users = {
        reports_load    = { schema = "reports", grants = ["SELECT, INSERT, UPDATE, DELETE ON `reports`.*"] }
        reports_migrate = { schema = "reports", grants = ["${local.migration_rights} ON `reports`.*"] }
        reports_ui      = { schema = "reports", grants = ["SELECT ON `reports`.*"] }
      }
    }
  } : {})
}

module "database" {
  source   = "../../modules/mariadb"
  for_each = local.databases

  name          = "${local.prefix}-${each.key}"
  vpc_id        = module.network.vpc_id
  subnet_ids    = module.network.subnet_ids["data"]
  database_name = each.key
  users         = each.value.users
  client_security_group_ids = merge(
    { for name in each.value.clients : name => aws_security_group.service[name].id },
    { operations = aws_security_group.operations.id },
    var.database_users_created ? { rotation = aws_security_group.rotation.id } : {},
  )

  instance_class = var.databases[each.key].instance_class
  storage_gb     = var.databases[each.key].storage_gb
  max_storage_gb = var.databases[each.key].max_storage_gb
  multi_az       = var.databases[each.key].multi_az
  replica_count  = var.databases[each.key].replica_count
  parameters     = { max_connections = tostring(var.database_max_connections) }

  deletion_protection   = var.protected
  backup_retention_days = var.protected ? 35 : 1
  backup_window         = var.maintenance.backup_window
  maintenance_window    = var.maintenance.maintenance_window
  rotation_lambda_arn   = var.database_users_created ? aws_serverlessapplicationrepository_cloudformation_stack.rotation[0].outputs["RotationLambdaARN"] : null

  secret_prefix       = "${local.prefix}/db"
  kms_key_arn         = module.key["data"].arn
  secrets_kms_key_arn = module.key["secrets"].arn
  logs_kms_key_arn    = module.key["logs"].arn
  log_retention_days  = var.log_retention_days
}

# --- Rotation of database passwords ------------------------------------------

resource "aws_security_group" "rotation" {
  name        = "${local.prefix}-secret-rotation"
  description = "Function that changes database passwords"
  vpc_id      = module.network.vpc_id
  tags        = { Name = "${local.prefix}-secret-rotation" }
}

resource "aws_vpc_security_group_egress_rule" "rotation" {
  for_each          = { database = 3306, secrets = 443 }
  security_group_id = aws_security_group.rotation.id
  description       = "To ${each.key}"
  cidr_ipv4         = local.network_cidr
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

# Function published by AWS for this purpose.
resource "aws_serverlessapplicationrepository_cloudformation_stack" "rotation" {
  count          = var.database_users_created ? 1 : 0
  name           = "${local.prefix}-secret-rotation"
  application_id = "arn:aws:serverlessrepo:us-east-1:297356227824:applications/SecretsManagerRDSMariaDBRotationSingleUser"
  capabilities   = ["CAPABILITY_IAM", "CAPABILITY_RESOURCE_POLICY"]
  parameters = {
    functionName        = "${local.prefix}-secret-rotation"
    endpoint            = "https://secretsmanager.${var.region}.amazonaws.com"
    vpcSubnetIds        = join(",", module.network.subnet_ids["app"])
    vpcSecurityGroupIds = aws_security_group.rotation.id
    kmsKeyArn           = module.key["secrets"].arn
  }
}

# --- Cache, events, logs -----------------------------------------------------

module "cache" {
  source = "../../modules/cache"

  name       = local.prefix
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.subnet_ids["data"]
  client_security_group_ids = merge(
    { for name in concat(local.wordpress_services, local.crm_services) : name => aws_security_group.service[name].id },
    { operations = aws_security_group.operations.id },
  )
  node_type           = var.cache.node_type
  nodes               = var.cache.nodes
  snapshot_days       = var.protected ? 7 : 0
  maintenance_window  = var.maintenance.maintenance_window
  secret_prefix       = local.prefix
  kms_key_arn         = module.key["data"].arn
  secrets_kms_key_arn = module.key["secrets"].arn
}

module "kafka" {
  source = "../../modules/kafka"

  name       = local.prefix
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.subnet_ids["analytics"]
  client_security_group_ids = merge(
    { for name in local.service_names : name => aws_security_group.service[name].id if name != "otel-collector" },
    # Data science reads events through the VPN; the IAM role limits it to reading.
    { operations = aws_security_group.operations.id, vpn = module.vpn.security_group_id },
  )
  instance_type   = var.kafka.instance_type
  storage_gb      = var.kafka.storage_gb
  max_storage_gb  = var.kafka.max_storage_gb
  retention_hours = var.kafka.retention_hours
  topics = {
    "ecom.orders"          = 6
    "ecom.payments"        = 6
    "ecom.customer-events" = 12
    "crm.changes"          = 6
    "crm.jobs"             = 6
    "ai.conversations"     = 6
    "ai.evaluations"       = 3
    "platform.audit"       = 3
  }
  kms_key_arn        = module.key["data"].arn
  logs_kms_key_arn   = module.key["logs"].arn
  log_retention_days = var.log_retention_days
}

module "clickhouse" {
  source = "../../modules/clickhouse"

  name       = local.prefix
  vpc_id     = module.network.vpc_id
  vpc_cidr   = local.network_cidr
  subnet_ids = module.network.subnet_ids["analytics"]
  client_security_group_ids = {
    logging    = aws_security_group.service["logging"].id
    grafana    = module.observability.grafana_security_group_id
    vpn        = module.vpn.security_group_id
    operations = aws_security_group.operations.id
  }
  private_zone_id      = aws_route53_zone.internal.zone_id
  internal_domain      = local.internal_domain
  certificate_arn      = aws_acm_certificate_validation.regional.certificate_arn
  private_ca_arn       = aws_acmpca_certificate_authority_certificate.this.certificate_authority_arn
  image                = local.images["clickhouse"]
  data_nodes           = var.clickhouse.data_nodes
  data_instance_type   = var.clickhouse.data_instance_type
  keeper_instance_type = var.clickhouse.keeper_instance_type
  data_storage_gb      = var.clickhouse.data_storage_gb
  data_retention_days  = var.clickhouse.data_retention_days
  deletion_protection  = var.protected
  backup_tag           = var.protected ? "daily" : "none"
  secret_prefix        = local.prefix
  kms_key_arn          = module.key["data"].arn
  secrets_kms_key_arn  = module.key["secrets"].arn
  alarm_topic_arn      = local.topics["critical"]
}

# --- Files -------------------------------------------------------------------

data "aws_iam_policy_document" "media" {
  statement {
    sid       = "ReadThroughCloudFront"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.prefix}-media-${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [module.edge.website_distribution_arn]
    }
  }
}

# Images and video of the catalog. Not public: only CloudFront reads it.
module "media" {
  source              = "../../modules/s3-bucket"
  name                = "${local.prefix}-media-${local.account_id}"
  kms_key_arn         = module.key["data"].arn
  intelligent_tiering = true
  backup_tag          = var.protected ? "daily" : "none"
  policy_documents    = [data.aws_iam_policy_document.media.json]
}

# Documents and exports of the CRM.
module "files" {
  source              = "../../modules/s3-bucket"
  name                = "${local.prefix}-files-${local.account_id}"
  kms_key_arn         = module.key["data"].arn
  intelligent_tiering = true
  backup_tag          = var.protected ? "daily" : "none"
}

data "aws_iam_policy_document" "access_logs" {
  statement {
    sid       = "LoadBalancerLogs"
    actions   = ["s3:PutObject"]
    resources = [for name in ["edge", "access"] : "arn:aws:s3:::${local.prefix}-access-logs-${local.account_id}/${name}/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
    }
  }
  # The network load balancer for other locations writes through another service of AWS.
  statement {
    sid       = "NetworkLoadBalancerLogs"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.prefix}-access-logs-${local.account_id}/customer-api/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
  statement {
    sid       = "NetworkLoadBalancerCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = ["arn:aws:s3:::${local.prefix}-access-logs-${local.account_id}"]
    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

# Load balancer logs contain addresses of customers and stay in the region of the cell.
module "access_logs" {
  source           = "../../modules/s3-bucket"
  name             = "${local.prefix}-access-logs-${local.account_id}"
  expiration_days  = 90
  policy_documents = [data.aws_iam_policy_document.access_logs.json]
}

# --- Secrets of external services: created empty, filled by hand -------------

resource "aws_secretsmanager_secret" "external" {
  for_each = {
    payment-gateways = "Access to payment gateways and keys for checking their webhooks"
    banking-api      = "Access to banking APIs and keys for checking their webhooks"
    crm-app          = "Application key of the CRM"
    wordpress-salts  = "Keys and salts of WordPress"
    mobile-api       = "Signing keys of the mobile API and push services"
    locations        = "The same in all locations: key for hashes of e-mail addresses in the customer directory, keys that sign requests between locations"
  }
  name        = "${local.prefix}/external/${each.key}"
  description = each.value
  kms_key_id  = module.key["secrets"].arn
}
