# ClickHouse on own EC2 servers: two copies of the data in two zones, three keepers.
# The programs run as rootless Podman containers, set up only by cloud-init. There is no SSH; administration goes through
# Session Manager, which works only from the VPN.
data "aws_region" "current" {}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

locals {
  servers = { for index in range(var.data_nodes) : "data-${index}" => index }
  keepers = { for index in range(3) : "keeper-${index}" => index }
  users   = ["ingest", "grafana", "datascience"]
  hosts   = merge(local.servers, local.keepers)
}

# --- Names -------------------------------------------------------------------

resource "aws_route53_record" "node" {
  for_each = local.hosts
  zone_id  = var.private_zone_id
  name     = "${each.key}.clickhouse.${var.internal_domain}"
  type     = "A"
  ttl      = 60
  records  = [startswith(each.key, "data") ? aws_instance.data[each.key].private_ip : aws_instance.keeper[each.key].private_ip]
}

# --- Secrets -----------------------------------------------------------------

ephemeral "random_password" "user" {
  for_each = toset(concat(local.users, ["admin", "interserver"]))
  length   = 40
  special  = false
}

resource "aws_secretsmanager_secret" "user" {
  for_each    = toset(concat(local.users, ["admin", "interserver"]))
  name        = "${var.secret_prefix}/clickhouse/${each.key}"
  description = "ClickHouse user ${each.key}"
  kms_key_id  = var.secrets_kms_key_arn
}

resource "aws_secretsmanager_secret_version" "user" {
  for_each                 = aws_secretsmanager_secret.user
  secret_id                = each.value.id
  secret_string_wo         = ephemeral.random_password.user[each.key].result
  secret_string_wo_version = var.password_version
}

# --- Network -----------------------------------------------------------------

resource "aws_security_group" "node" {
  name        = "${var.name}-clickhouse"
  description = "ClickHouse servers and keepers"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-clickhouse" }
}

resource "aws_security_group" "lb" {
  name        = "${var.name}-clickhouse-lb"
  description = "Entry of ClickHouse"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-clickhouse-lb" }
}

resource "aws_vpc_security_group_ingress_rule" "clients" {
  for_each                     = var.client_security_group_ids
  security_group_id            = aws_security_group.lb.id
  referenced_security_group_id = each.value
  description                  = "ClickHouse HTTPS from ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
}

resource "aws_vpc_security_group_egress_rule" "lb" {
  security_group_id            = aws_security_group.lb.id
  referenced_security_group_id = aws_security_group.node.id
  description                  = "To servers"
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
}

resource "aws_vpc_security_group_ingress_rule" "lb" {
  security_group_id            = aws_security_group.node.id
  referenced_security_group_id = aws_security_group.lb.id
  description                  = "HTTPS from the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
}

resource "aws_vpc_security_group_ingress_rule" "cluster" {
  for_each = {
    native_tls  = 9440
    interserver = 9010
    keeper_tls  = 9281
    raft        = 9234
  }
  security_group_id            = aws_security_group.node.id
  referenced_security_group_id = aws_security_group.node.id
  description                  = "Between nodes: ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
}

resource "aws_vpc_security_group_egress_rule" "node" {
  for_each = {
    internal = { cidr = var.vpc_cidr, from = 443, to = 9440, text = "Nodes and private endpoints" }
    packages = { cidr = "0.0.0.0/0", from = 443, to = 443, text = "Registry and S3; names are limited by the DNS firewall" }
    ubuntu   = { cidr = "0.0.0.0/0", from = 80, to = 80, text = "Signed Ubuntu packages" }
  }
  security_group_id = aws_security_group.node.id
  cidr_ipv4         = each.value.cidr
  description       = each.value.text
  ip_protocol       = "tcp"
  from_port         = each.value.from
  to_port           = each.value.to
}

# --- Rights ------------------------------------------------------------------

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "node" {
  statement {
    sid       = "ReadOwnSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [for secret in aws_secretsmanager_secret.user : secret.arn]
  }
  statement {
    sid       = "DecryptSecrets"
    actions   = ["kms:Decrypt"]
    resources = [var.secrets_kms_key_arn]
  }
  statement {
    sid       = "ShortLivedCertificates"
    actions   = ["acm-pca:IssueCertificate", "acm-pca:GetCertificate", "acm-pca:GetCertificateAuthorityCertificate"]
    resources = [var.private_ca_arn]
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.name}-clickhouse"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

resource "aws_iam_role_policy" "node" {
  name   = "clickhouse"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node.json
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "metrics" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Pull the image from our own registry.
resource "aws_iam_role_policy_attachment" "registry" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
}

resource "aws_iam_instance_profile" "node" {
  name = "${var.name}-clickhouse"
  role = aws_iam_role.node.name
}

# --- Servers -----------------------------------------------------------------

locals {
  user_data = {
    for host in keys(local.hosts) : host => templatefile("${path.module}/templates/setup.sh.tftpl", {
      host              = host
      role              = startswith(host, "data") ? "server" : "keeper"
      index             = local.hosts[host]
      region            = data.aws_region.current.region
      domain            = "clickhouse.${var.internal_domain}"
      data_hosts        = sort(keys(local.servers))
      keeper_hosts      = sort(keys(local.keepers))
      image             = var.image
      private_ca_arn    = var.private_ca_arn
      secret_prefix     = "${var.secret_prefix}/clickhouse"
      data_retention    = var.data_retention_days
      metrics_namespace = "ClickHouse/${var.name}"
    })
  }
}

resource "aws_instance" "data" {
  for_each = local.servers

  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = var.data_instance_type
  subnet_id              = var.subnet_ids[each.value]
  vpc_security_group_ids = [aws_security_group.node.id]
  iam_instance_profile   = aws_iam_instance_profile.node.name
  user_data_base64       = base64gzip(local.user_data[each.key])
  ebs_optimized          = true
  monitoring             = true

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    kms_key_id  = var.kms_key_arn
    volume_type = "gp3"
    volume_size = 30
  }

  tags = { Name = "${var.name}-clickhouse-${each.key}" }

  lifecycle {
    # A new image or setup replaces servers one by one, on purpose: claude/runbooks.md.
    ignore_changes = [ami, user_data_base64]
  }

  # The setup needs these at the first start.
  depends_on = [aws_secretsmanager_secret_version.user, aws_iam_role_policy.node, aws_iam_role_policy_attachment.registry]
}

resource "aws_ebs_volume" "data" {
  for_each          = local.servers
  availability_zone = aws_instance.data[each.key].availability_zone
  size              = var.data_storage_gb
  type              = "gp3"
  encrypted         = true
  kms_key_id        = var.kms_key_arn
  tags              = { Name = "${var.name}-clickhouse-${each.key}", Backup = var.backup_tag }
}

resource "aws_volume_attachment" "data" {
  for_each    = local.servers
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.data[each.key].id
  instance_id = aws_instance.data[each.key].id
}

resource "aws_instance" "keeper" {
  for_each = local.keepers

  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = var.keeper_instance_type
  subnet_id              = var.subnet_ids[each.value]
  vpc_security_group_ids = [aws_security_group.node.id]
  iam_instance_profile   = aws_iam_instance_profile.node.name
  user_data_base64       = base64gzip(local.user_data[each.key])
  ebs_optimized          = true
  monitoring             = true

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    kms_key_id  = var.kms_key_arn
    volume_type = "gp3"
    volume_size = 30
  }

  tags = { Name = "${var.name}-clickhouse-${each.key}" }

  lifecycle {
    ignore_changes = [ami, user_data_base64]
  }

  # The setup needs these at the first start.
  depends_on = [aws_secretsmanager_secret_version.user, aws_iam_role_policy.node, aws_iam_role_policy_attachment.registry]
}

# --- Entry -------------------------------------------------------------------

resource "aws_lb" "this" {
  name                             = "${var.name}-clickhouse"
  internal                         = true
  load_balancer_type               = "network"
  security_groups                  = [aws_security_group.lb.id]
  subnets                          = var.subnet_ids
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.deletion_protection
}

resource "aws_lb_target_group" "this" {
  name     = "${var.name}-clickhouse"
  port     = 8443
  protocol = "TLS"
  vpc_id   = var.vpc_id
  health_check {
    protocol = "HTTPS"
    path     = "/replicas_status"
    matcher  = "200"
  }
}

resource "aws_lb_target_group_attachment" "this" {
  for_each         = aws_instance.data
  target_group_arn = aws_lb_target_group.this.arn
  target_id        = each.value.id
}

resource "aws_lb_listener" "this" {
  load_balancer_arn = aws_lb.this.arn
  port              = 8443
  protocol          = "TLS"
  certificate_arn   = var.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_route53_record" "entry" {
  zone_id = var.private_zone_id
  name    = "clickhouse.${var.internal_domain}"
  type    = "A"
  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = false
  }
}

# --- Alarms ------------------------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "status" {
  for_each            = merge(aws_instance.data, aws_instance.keeper)
  alarm_name          = "${var.name}-clickhouse-${each.key}-down"
  alarm_description   = "Server does not answer. Runbook: claude/runbooks.md#clickhouse"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  dimensions          = { InstanceId = each.value.id }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "disk" {
  for_each            = local.servers
  alarm_name          = "${var.name}-clickhouse-${each.key}-disk"
  alarm_description   = "Data disk above 80 %. Runbook: claude/runbooks.md#clickhouse"
  namespace           = "ClickHouse/${var.name}"
  metric_name         = "disk_used_percent"
  dimensions          = { host = each.key }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [var.alarm_topic_arn]
  ok_actions          = [var.alarm_topic_arn]
}
