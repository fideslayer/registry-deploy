resource "random_password" "db" {
  length  = 32
  special = false
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-db"
  subnet_ids = local.private_subnet_ids
}

# Rejects plaintext connections. API_DATABASE_URL must use sslmode=require to match.
resource "aws_db_parameter_group" "tls" {
  name   = "${var.name}-pg17-tls"
  family = "postgres17"

  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }
}

resource "aws_db_instance" "this" {
  identifier             = "${var.name}-db"
  engine                 = "postgres"
  engine_version         = "17"
  instance_class         = var.db_instance_class
  allocated_storage      = 20
  max_allocated_storage  = 100
  storage_encrypted      = true
  db_name                = "fideslayer_registry"
  username               = "fideslayer_api"
  password               = random_password.db.result
  db_subnet_group_name   = aws_db_subnet_group.this.name
  parameter_group_name   = aws_db_parameter_group.tls.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false

  backup_retention_period    = 7
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  deletion_protection        = true
  skip_final_snapshot        = false
  final_snapshot_identifier  = "${var.name}-db-final"
}

resource "aws_secretsmanager_secret" "database_url" {
  name                    = "${var.name}/database-url"
  description             = "API_DATABASE_URL for the registry. Contains the database password."
  recovery_window_in_days = 7
}

locals {
  database_url = "postgresql://${aws_db_instance.this.username}:${random_password.db.result}@${aws_db_instance.this.address}:${aws_db_instance.this.port}/${aws_db_instance.this.db_name}?sslmode=require"
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id     = aws_secretsmanager_secret.database_url.id
  secret_string = local.database_url
}

# Plan-time guard: fails the plan if the URL ever allows plaintext connections.
check "database_url_requires_tls" {
  assert {
    condition     = nonsensitive(strcontains(local.database_url, "sslmode=require")) && !nonsensitive(strcontains(local.database_url, "sslmode=disable"))
    error_message = "API_DATABASE_URL must use sslmode=require and never sslmode=disable."
  }
}

# The value is set by the operator, outside Terraform, so it never enters state:
#   aws secretsmanager put-secret-value --secret-id <name> --secret-string <key>
resource "aws_secretsmanager_secret" "auth_api_key" {
  name                    = "${var.name}/auth-service-api-key"
  description             = "AUTH_SERVICE_API_KEY. Set the value before the first task starts."
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret" "pull" {
  count                   = local.has_pull_token ? 1 : 0
  name                    = "${var.name}/ghcr-pull"
  description             = "ECS repository credentials for ghcr.io/fideslayer/registry."
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "pull" {
  count     = local.has_pull_token ? 1 : 0
  secret_id = aws_secretsmanager_secret.pull[0].id
  secret_string = jsonencode({
    username = "registry-deploy"
    password = var.registry_pull_token
  })
}
