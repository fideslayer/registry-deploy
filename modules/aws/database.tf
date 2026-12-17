resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-db"
  subnet_ids = local.private_subnet_ids
}

# Forces TLS on every connection. The URL in the database secret must use sslmode=require.
resource "aws_db_parameter_group" "tls" {
  name   = "${var.name}-pg17-tls"
  family = "postgres17"

  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }
}

# RDS creates and rotates the master password in Secrets Manager. Terraform never
# sees the password, so it stays out of state.
resource "aws_db_instance" "this" {
  identifier                  = "${var.name}-db"
  engine                      = "postgres"
  engine_version              = "17"
  instance_class              = var.db_instance_class
  allocated_storage           = 20
  max_allocated_storage       = 100
  storage_encrypted           = true
  db_name                     = "fideslayer_registry"
  username                    = "fideslayer_api"
  manage_master_user_password = true
  db_subnet_group_name        = aws_db_subnet_group.this.name
  parameter_group_name        = aws_db_parameter_group.tls.name
  vpc_security_group_ids      = [aws_security_group.db.id]
  publicly_accessible         = false
  multi_az                    = false

  backup_retention_period    = 7
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  deletion_protection        = true
  skip_final_snapshot        = false
  final_snapshot_identifier  = "${var.name}-db-final"
}

# Plan-time guard: fails the plan if the parameter group stops forcing TLS.
check "rds_requires_tls" {
  assert {
    condition     = contains([for p in aws_db_parameter_group.tls.parameter : p.value if p.name == "rds.force_ssl"], "1")
    error_message = "rds.force_ssl must be 1. Plaintext database connections must stay off."
  }
}

# ECS cannot build a URL from fields of another secret. The registry reads only
# API_DATABASE_URL, so the operator writes this secret once after apply. See README.
# The value is never set by Terraform, so it never enters state.
resource "aws_secretsmanager_secret" "database_url" {
  name                    = "${var.name}/database-url"
  description             = "API_DATABASE_URL for the registry. Set after apply from the RDS master secret. Use sslmode=require."
  recovery_window_in_days = 7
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
