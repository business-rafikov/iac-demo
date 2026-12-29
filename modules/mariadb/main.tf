# One MariaDB server with its own network rules, users and secrets.
locals {
  family = "mariadb${join(".", slice(split(".", var.engine_version), 0, 2))}"
}

resource "aws_db_subnet_group" "this" {
  name       = var.name
  subnet_ids = var.subnet_ids
}

resource "aws_security_group" "this" {
  name        = "${var.name}-db"
  description = "MariaDB ${var.name}"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-db" }
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each                     = var.client_security_group_ids
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = each.value
  description                  = "MariaDB from ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name}-"
  family      = local.family

  dynamic "parameter" {
    for_each = merge({
      require_secure_transport = "1"
      character_set_server     = "utf8mb4"
      slow_query_log           = "1"
      long_query_time          = "0.5"
      log_output               = "FILE"
      binlog_format            = "ROW"
    }, var.parameters)
    content {
      name         = parameter.key
      value        = parameter.value
      apply_method = "pending-reboot"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

data "aws_iam_policy_document" "monitoring_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  name               = "${var.name}-rds-monitoring"
  assume_role_policy = data.aws_iam_policy_document.monitoring_assume.json
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "this" {
  identifier     = var.name
  engine         = "mariadb"
  engine_version = var.engine_version
  instance_class = var.instance_class
  db_name        = var.database_name
  port           = 3306

  allocated_storage     = var.storage_gb
  max_allocated_storage = var.max_storage_gb
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  # RDS creates and rotates the administrator password; it is never in the state.
  username                      = "dbadmin"
  manage_master_user_password   = true
  master_user_secret_kms_key_id = var.secrets_kms_key_arn

  multi_az               = var.multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.this.id]
  publicly_accessible    = false
  ca_cert_identifier     = "rds-ca-rsa2048-g1"
  parameter_group_name   = aws_db_parameter_group.this.name

  backup_retention_period   = var.backup_retention_days
  backup_window             = var.backup_window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = !var.deletion_protection
  final_snapshot_identifier = var.deletion_protection ? "${var.name}-final" : null

  auto_minor_version_upgrade      = true
  enabled_cloudwatch_logs_exports = ["error", "slowquery"]
  monitoring_interval             = 60
  monitoring_role_arn             = aws_iam_role.monitoring.arn

  tags = { Backup = var.deletion_protection ? "daily" : "none" }

  depends_on = [aws_cloudwatch_log_group.this]
}

resource "aws_db_instance" "replica" {
  count = var.replica_count

  identifier             = "${var.name}-replica-${count.index}"
  replicate_source_db    = aws_db_instance.this.identifier
  instance_class         = var.instance_class
  max_allocated_storage  = var.max_storage_gb
  storage_type           = "gp3"
  storage_encrypted      = true
  vpc_security_group_ids = [aws_security_group.this.id]
  publicly_accessible    = false
  ca_cert_identifier     = "rds-ca-rsa2048-g1"
  parameter_group_name   = aws_db_parameter_group.this.name

  deletion_protection        = var.deletion_protection
  skip_final_snapshot        = true
  auto_minor_version_upgrade = true
  monitoring_interval        = 60
  monitoring_role_arn        = aws_iam_role.monitoring.arn
  copy_tags_to_snapshot      = true
  tags                       = { Backup = "none" }
}

resource "aws_cloudwatch_log_group" "this" {
  for_each          = toset(["error", "slowquery"])
  name              = "/aws/rds/instance/${var.name}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn
}

# --- Users of applications ---------------------------------------------------
# Passwords are ephemeral values and write-only arguments: neither state nor plan has them.

ephemeral "random_password" "user" {
  for_each = var.users
  length   = 40
  special  = false
}

resource "aws_secretsmanager_secret" "user" {
  for_each                = var.users
  name                    = "${var.secret_prefix}/${each.key}"
  description             = "MariaDB user ${each.key} of ${var.name}"
  kms_key_id              = var.secrets_kms_key_arn
  recovery_window_in_days = var.deletion_protection ? 30 : 7
}

resource "aws_secretsmanager_secret_version" "user" {
  for_each  = var.users
  secret_id = aws_secretsmanager_secret.user[each.key].id
  secret_string_wo = jsonencode({
    engine   = "mariadb"
    host     = each.value.use_replica && var.replica_count > 0 ? aws_db_instance.replica[0].address : aws_db_instance.this.address
    port     = 3306
    dbname   = each.value.schema
    username = each.key
    password = ephemeral.random_password.user[each.key].result
  })
  secret_string_wo_version = var.password_version

  lifecycle {
    # Afterwards the rotation function owns the value.
    ignore_changes = [secret_string_wo_version]
  }
}

resource "aws_secretsmanager_secret_rotation" "user" {
  for_each            = var.rotation_lambda_arn == null ? {} : { for name, user in var.users : name => user if !user.use_replica }
  secret_id           = aws_secretsmanager_secret.user[each.key].id
  rotation_lambda_arn = var.rotation_lambda_arn
  rotate_immediately  = false
  rotation_rules {
    automatically_after_days = 30
  }
}
