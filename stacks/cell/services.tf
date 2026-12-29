# All services in one table. Differences between environments are only sizes (var.services).
resource "aws_ecs_cluster" "this" {
  name = local.prefix
  setting {
    name  = "containerInsights"
    value = "enhanced"
  }
  configuration {
    execute_command_configuration {
      kms_key_id = module.key["logs"].arn
      logging    = "OVERRIDE"
      log_configuration {
        cloud_watch_encryption_enabled = true
        cloud_watch_log_group_name     = aws_cloudwatch_log_group.sessions.name
      }
    }
  }
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
}

resource "aws_service_discovery_http_namespace" "this" {
  name        = local.prefix
  description = "Names of services for encrypted internal connections"
}

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "service_connect_key" {
  statement {
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:GenerateDataKeyPair", "kms:DescribeKey"]
    resources = [module.key["secrets"].arn]
  }
}

resource "aws_iam_role" "service_connect" {
  name               = "${local.prefix}-service-connect-tls"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "service_connect" {
  role       = aws_iam_role.service_connect.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSInfrastructureRolePolicyForServiceConnectTransportLayerSecurity"
}

resource "aws_iam_role_policy" "service_connect" {
  name   = "key"
  role   = aws_iam_role.service_connect.id
  policy = data.aws_iam_policy_document.service_connect_key.json
}

locals {
  port = 8080

  db_secret = {
    for user in flatten([for database, config in local.databases : [for name in keys(config.users) : { database = database, name = name }]]) :
    user.name => module.database[user.database].user_secret_arns[user.name]
  }
  external = { for name, secret in aws_secretsmanager_secret.external : name => secret.arn }

  # Each secret is one JSON document with host, user and password: the program reads it at the start.
  cache_environment = { CACHE_URL = "rediss://${module.cache.address}:6379" }

  # exposure: edge = customers, access = VPN, null = internal or worker.
  # dns = name for other services; calls = services it may call.
  services = {
    # --- Website
    wordpress-web = {
      image    = "wordpress", exposure = "edge", hosts = [local.base_domain], paths = ["/*"], priority = 100
      calls    = ["crm-api"], internet = true, canary = true, predictive = true
      env      = merge(local.cache_environment, { WP_ADMIN_ENABLED = "false", MEDIA_BUCKET = module.media.id, MEDIA_URL = "https://${local.base_domain}/media" })
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["wordpress_app"], CACHE_TOKEN = module.cache.secret_arn, WORDPRESS_SALTS = local.external["wordpress-salts"], PAYMENT_GATEWAYS = local.external["payment-gateways"] }
      policies = ["kafka", "flags", "media"]
    }
    wordpress-admin = {
      image    = "wordpress", exposure = "access", hosts = ["wordpress.${local.internal_domain}"], paths = ["/*"], priority = 100
      calls    = ["crm-api"], internet = true
      env      = merge(local.cache_environment, { WP_ADMIN_ENABLED = "true", MEDIA_BUCKET = module.media.id, MEDIA_URL = "https://${local.base_domain}/media" })
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["wordpress_app"], CACHE_TOKEN = module.cache.secret_arn, WORDPRESS_SALTS = local.external["wordpress-salts"] }
      policies = ["kafka", "flags", "media"]
    }
    # Own pool: load on the website cannot delay confirmations of payments.
    wordpress-webhooks = {
      image    = "wordpress", exposure = "edge", hosts = ["hooks.${local.base_domain}"], paths = ["/webhooks/payments/*"], priority = 10
      calls    = ["crm-api"], internet = true
      env      = merge(local.cache_environment, { WP_ADMIN_ENABLED = "false" })
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["wordpress_app"], CACHE_TOKEN = module.cache.secret_arn, WORDPRESS_SALTS = local.external["wordpress-salts"], PAYMENT_GATEWAYS = local.external["payment-gateways"] }
      policies = ["kafka", "flags"]
    }

    # --- CRM
    crm-web = {
      image = "crm", exposure = "access", hosts = ["crm.${local.internal_domain}"], paths = ["/*"], priority = 110
      calls = ["rag-agent"], command = ["/app/start", "web"]
      env   = merge(local.cache_environment, local.location_environment, { FILES_BUCKET = module.files.id, MEDIA_BUCKET = module.media.id })
      secrets = merge(
        { DATABASE_CREDENTIALS = local.db_secret["crm_app"], EVALUATION_DATABASE_CREDENTIALS = local.db_secret["evaluation_ui"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], LOCATION_KEYS = local.external["locations"] },
        local.has_reports ? { REPORTS_DATABASE_CREDENTIALS = local.db_secret["reports_ui"] } : {},
      )
      policies = ["kafka", "flags", "media", "files", "directory"]
    }
    crm-api = {
      image    = "crm", dns = "crm-api", command = ["/app/start", "api"]
      calls    = ["rag-agent"], internet = true, predictive = true
      env      = merge(local.cache_environment, local.location_environment, { FILES_BUCKET = module.files.id, MEDIA_BUCKET = module.media.id })
      secrets  = { LOCATION_KEYS = local.external["locations"], DATABASE_CREDENTIALS = local.db_secret["crm_app"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], BANKING_API = local.external["banking-api"] }
      policies = ["kafka", "flags", "media", "files", "directory"]
    }
    crm-webhooks = {
      image    = "crm", exposure = "edge", hosts = ["hooks.${local.base_domain}"], paths = ["/webhooks/banking/*"], priority = 11
      command  = ["/app/start", "webhooks"]
      env      = local.cache_environment
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["crm_app"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], BANKING_API = local.external["banking-api"] }
      policies = ["kafka", "flags"]
    }
    # Jobs caused by requests: e-mails, synchronization, events.
    crm-worker = {
      image    = "crm", command = ["/app/start", "worker", "--queue=default"], backlog = 50
      calls    = ["rag-agent"], internet = true
      env      = merge(local.cache_environment, local.location_environment, { FILES_BUCKET = module.files.id, MEDIA_BUCKET = module.media.id })
      secrets  = { LOCATION_KEYS = local.external["locations"], DATABASE_CREDENTIALS = local.db_secret["crm_app"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], BANKING_API = local.external["banking-api"] }
      policies = ["kafka", "flags", "media", "files", "directory"]
    }
    # The scheduler only puts due jobs into the queue "scheduled". Exactly one runs.
    crm-scheduler = {
      image    = "crm", command = ["/app/start", "scheduler"], single = true
      env      = local.cache_environment
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["crm_app"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"] }
      policies = ["kafka", "flags"]
    }
    # Thousands to tens of thousands of scheduled jobs per day run here, away from servers
    # that answer requests, and grow with the number of waiting jobs.
    crm-jobs = {
      image = "crm", command = ["/app/start", "worker", "--queue=scheduled"], backlog = 100, spot = 50
      calls = ["rag-agent"], internet = true
      env   = merge(local.cache_environment, { CATALOG_EXCHANGE_BUCKET = local.exchange_bucket, REPORTS_EXCHANGE_BUCKET = local.reports_exchange.bucket, REPORTS_EXCHANGE_PREFIX = local.reports_exchange.prefix, FILES_BUCKET = module.files.id, MEDIA_BUCKET = module.media.id })
      secrets = merge(
        { DATABASE_CREDENTIALS = local.db_secret["crm_app"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], BANKING_API = local.external["banking-api"] },
        local.has_reports ? { REPORTS_DATABASE_CREDENTIALS = local.db_secret["reports_load"] } : {},
      )
      policies = ["kafka", "flags", "media", "files", "exchange", "reports"]
    }

    # Answers questions of other locations about customers who are at home here, over a private
    # connection. Reads only; apart from crm-api, so that others cannot slow down this location.
    # No internal name: nobody inside calls it, and with one the port would expect the
    # certificates of Service Connect, which the network load balancer does not have.
    crm-locations = {
      image    = "crm", command = ["/app/start", "locations"], network = true
      env      = local.cache_environment
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["crm_locations"], CACHE_TOKEN = module.cache.secret_arn, APP_KEY_DOCUMENT = local.external["crm-app"], LOCATION_KEYS = local.external["locations"] }
      policies = ["kafka", "flags"]
    }

    # --- Mobile app
    mobile-api = {
      image    = "mobile-api", exposure = "edge", hosts = ["api.${local.base_domain}"], paths = ["/*"], priority = 90
      calls    = ["crm-api"], internet = true, canary = true, predictive = true
      secrets  = { SIGNING_KEYS = local.external["mobile-api"] }
      policies = ["kafka", "flags"]
    }

    # --- AI
    rag-agent = {
      image    = "rag-agent", dns = "rag-agent"
      calls    = ["crm-api"]
      env      = { MODEL_A = local.ai_models["a"].id, MODEL_B = local.ai_models["b"].id, GUARDRAIL_ID = aws_bedrock_guardrail.this.guardrail_id, GUARDRAIL_VERSION = aws_bedrock_guardrail_version.this.version }
      secrets  = { CRM_READ_CREDENTIALS = local.db_secret["rag_reader"], INDEX_CREDENTIALS = local.db_secret["rag_index"] }
      policies = ["kafka", "flags", "ai"]
    }
    evaluation = {
      image    = "evaluation"
      env      = { MODEL_A = local.ai_models["a"].id, MODEL_B = local.ai_models["b"].id }
      secrets  = { DATABASE_CREDENTIALS = local.db_secret["evaluation_app"] }
      policies = ["kafka", "flags", "ai"]
    }

    # --- Platform
    # Receives records over HTTP and reads all Kafka topics; writes both to ClickHouse.
    logging = {
      image    = "logging", dns = "logging"
      env      = { CLICKHOUSE_URL = module.clickhouse.url, CLICKHOUSE_USER = "ingest" }
      secrets  = { CLICKHOUSE_PASSWORD = module.clickhouse.secret_arns["ingest"] }
      policies = ["kafka"]
    }
    otel-collector = {
      image    = "otel-collector", dns = "otel-collector", port = 4318, own_health = false
      command  = ["--config=env:COLLECTOR_CONFIG"]
      env      = { COLLECTOR_CONFIG = local.collector_config }
      policies = ["telemetry"]
    }
  }

  collector_config = templatefile("${path.module}/templates/otel-collector.yaml.tftpl", {
    region      = var.region
    write_url   = module.observability.prometheus_write_url
    environment = var.environment
    cell        = var.cell
  })

  common_environment = {
    APP_ENVIRONMENT             = var.environment
    APP_CELL                    = var.cell
    APP_PORT                    = tostring(local.port)
    AWS_REGION                  = var.region
    OTEL_EXPORTER_OTLP_ENDPOINT = "http://otel-collector:4318"
    OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
    OTEL_RESOURCE_ATTRIBUTES    = "deployment.environment.name=${var.environment},cell=${var.cell}"
    LOGGING_URL                 = "http://logging:${local.port}"
    CRM_API_URL                 = "http://crm-api:${local.port}"
    RAG_AGENT_URL               = "http://rag-agent:${local.port}"
    KAFKA_BROKERS               = module.kafka.bootstrap_brokers
    APPCONFIG_APPLICATION_ID    = module.feature_flags.application_id
    APPCONFIG_ENVIRONMENT_ID    = module.feature_flags.environment_id
    APPCONFIG_PROFILE_ID        = module.feature_flags.profile_id
  }
}

# One firewall group per service; other files refer to it by the name of the service.
resource "aws_security_group" "service" {
  for_each    = toset(local.service_names)
  name        = "${local.prefix}-${each.key}"
  description = "Service ${each.key}"
  vpc_id      = module.network.vpc_id
  tags        = { Name = "${local.prefix}-${each.key}" }
}

module "service" {
  source   = "../../modules/ecs-service"
  for_each = local.services

  prefix              = local.prefix
  short_prefix        = var.short_name
  name                = each.key
  cluster_arn         = aws_ecs_cluster.this.arn
  cluster_name        = aws_ecs_cluster.this.name
  vpc_id              = module.network.vpc_id
  vpc_cidr            = local.network_cidr
  subnet_ids          = module.network.subnet_ids["app"]
  security_group_id   = aws_security_group.service[each.key].id
  s3_prefix_list_id   = module.network.s3_prefix_list_id
  registry_account_id = local.shared_id

  image     = local.images[each.value.image]
  command   = try(each.value.command, null)
  cpu       = var.services[each.key].cpu
  memory    = var.services[each.key].memory
  min_tasks = var.services[each.key].min
  max_tasks = var.services[each.key].max
  port      = try(each.value.exposure, null) != null || try(each.value.dns, null) != null || try(each.value.network, false) ? try(each.value.port, local.port) : null

  single_instance    = try(each.value.single, false)
  backlog_target     = try(each.value.backlog, null)
  spot_share         = try(each.value.spot, 0)
  predictive_scaling = var.environment == "production" && try(each.value.predictive, false)
  office_hours       = var.office_hours

  environment = merge(
    each.key == "otel-collector" ? {} : local.common_environment,
    { OTEL_SERVICE_NAME = each.key },
    try(each.value.env, {}),
  )
  secrets = try(each.value.secrets, {})
  task_policy_documents = [
    for name in each.value.policies :
    name == "kafka" ? data.aws_iam_policy_document.kafka[each.key].json : local.policies[name]
  ]
  # Outside production some services of AWS have no private endpoint and are called through NAT.
  internet_egress         = try(each.value.internet, false) || !var.network.all_private_endpoints
  uses_dynamodb           = contains(local.location_services, each.key) && local.uses_directory
  dynamodb_prefix_list_id = module.network.dynamodb_prefix_list_id
  # Every own image contains this small program; it asks the service on its local port.
  health_command = try(each.value.own_health, true) ? ["CMD", "/app/healthcheck"] : null

  load_balancer = try(each.value.exposure, null) == null ? null : {
    listener_arn      = aws_lb_listener.this[each.value.exposure].arn
    arn_suffix        = aws_lb.this[each.value.exposure].arn_suffix
    security_group_id = aws_security_group.lb[each.value.exposure].id
    priority          = each.value.priority
    hosts             = each.value.hosts
    paths             = each.value.paths
    health_path       = "/healthz"
  }
  network_target = try(each.value.network, false) && length(local.other_locations) > 0 ? {
    arn               = aws_lb_target_group.customer_api[0].arn
    security_group_id = aws_security_group.customer_api[0].id
  } : null
  canary_percent = try(each.value.canary, false) ? var.edge.canary_percent : 0
  bake_minutes   = var.edge.bake_minutes

  internal_dns_name = try(each.value.dns, null)
  service_connect = {
    namespace_arn  = aws_service_discovery_http_namespace.this.arn
    private_ca_arn = aws_acmpca_certificate_authority_certificate.this.certificate_authority_arn
    kms_key_arn    = module.key["secrets"].arn
    tls_role_arn   = aws_iam_role.service_connect.arn
  }

  emergency_access    = contains(var.emergency_access_services, each.key)
  sessions_log_arn    = aws_cloudwatch_log_group.sessions.arn
  alarm_topic_arn     = local.topics["critical"]
  secrets_kms_key_arn = module.key["secrets"].arn
  logs_kms_key_arn    = module.key["logs"].arn
  log_retention_days  = var.log_retention_days

  depends_on = [aws_ecs_cluster_capacity_providers.this, aws_lb_listener.customer_api]
}

# --- Firewall between services: only the calls named in the table ------------

locals {
  # Everybody may send logs and telemetry.
  common_targets = ["logging", "otel-collector"]
  calls = merge([
    for caller, service in local.services : {
      for target in distinct(concat(try(service.calls, []), [for name in local.common_targets : name if name != caller])) :
      "${caller}-to-${target}" => { caller = caller, target = target }
    }
  ]...)
}

resource "aws_vpc_security_group_ingress_rule" "calls" {
  for_each                     = local.calls
  security_group_id            = aws_security_group.service[each.value.target].id
  referenced_security_group_id = aws_security_group.service[each.value.caller].id
  description                  = "From ${each.value.caller}"
  ip_protocol                  = "tcp"
  from_port                    = try(local.services[each.value.target].port, local.port)
  to_port                      = try(local.services[each.value.target].port, local.port)
}
