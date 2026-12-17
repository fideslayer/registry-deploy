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

# Terraform sets the master password. It stays in state, like the GCP module.
# Automatic rotation is off: a rotated password would leave API_DATABASE_URL stale.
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
  password               = random_password.database.result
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

# Plan-time guard: fails the plan if the parameter group stops forcing TLS.
check "rds_requires_tls" {
  assert {
    condition     = contains([for p in aws_db_parameter_group.tls.parameter : p.value if p.name == "rds.force_ssl"], "1")
    error_message = "rds.force_ssl must be 1. Plaintext database connections must stay off."
  }
}

resource "random_password" "database" {
  length  = 40
  special = false
}

# The registry reads only API_DATABASE_URL, so Terraform writes the full URL.
resource "aws_secretsmanager_secret" "database_url" {
  name                    = "${var.name}/database-url"
  description             = "API_DATABASE_URL for the registry. Written by Terraform. Uses sslmode=require."
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id     = aws_secretsmanager_secret.database_url.id
  secret_string = "postgresql://${aws_db_instance.this.username}:${random_password.database.result}@${aws_db_instance.this.address}:5432/${aws_db_instance.this.db_name}?sslmode=require"
}

# The value is set by the operator, outside Terraform, so it never enters state:
#   aws secretsmanager put-secret-value --secret-id <name> --secret-string <key>
resource "aws_secretsmanager_secret" "auth_api_key" {
  name                    = "${var.name}/auth-service-api-key"
  description             = "AUTH_SERVICE_API_KEY. Set the value before the first task starts."
  recovery_window_in_days = 7
}
