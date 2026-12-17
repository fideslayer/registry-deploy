resource "aws_ecs_cluster" "this" {
  name = var.name
}

resource "aws_cloudwatch_log_group" "registry" {
  name              = "/ecs/${var.name}"
  retention_in_days = 30
}

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Execution role only. The registry makes no AWS API calls, so the task role has no policies.
resource "aws_iam_role" "execution" {
  name               = "${var.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    actions = ["secretsmanager:GetSecretValue"]
    resources = compact([
      aws_secretsmanager_secret.database_url.arn,
      aws_secretsmanager_secret.auth_api_key.arn,
    ])
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name   = "read-registry-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution_secrets.json
}

locals {
  container_env = [
    { name = "API_BIND_ADDR", value = "0.0.0.0:8787" },
    { name = "API_BASE_URL", value = "https://${var.domain}" },
    { name = "API_ARTIFACTS_DIR", value = "/artifacts" },
    { name = "AUTH_SERVICE_URL", value = var.auth_service_url },
    { name = "REGISTRY_TOKEN_ISSUER", value = var.auth_service_url },
    { name = "REGISTRY_SCOPED_TOKEN_JWKS_URL", value = var.scoped_token_jwks_url },
    { name = "API_CORS_ALLOWED_ORIGINS", value = var.cors_origin },
    { name = "RUST_LOG", value = "info" },
  ]

  container_secrets = [
    { name = "API_DATABASE_URL", valueFrom = aws_secretsmanager_secret.database_url.arn },
    { name = "AUTH_SERVICE_API_KEY", valueFrom = aws_secretsmanager_secret.auth_api_key.arn },
  ]
}

resource "aws_ecs_task_definition" "registry" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn

  container_definitions = jsonencode([{
    name         = "registry"
    image        = "ghcr.io/fideslayer/registry:${var.registry_version}"
    essential    = true
    portMappings = [{ containerPort = 8787, protocol = "tcp" }]
    environment  = local.container_env
    secrets      = local.container_secrets
    mountPoints = [{
      sourceVolume  = "artifacts"
      containerPath = "/artifacts"
      readOnly      = false
    }]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.registry.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "registry"
      }
    }
  }])

  volume {
    name = "artifacts"

    efs_volume_configuration {
      file_system_id     = aws_efs_file_system.artifacts.id
      transit_encryption = "ENABLED"
    }
  }
}

resource "aws_ecs_service" "registry" {
  name                              = var.name
  cluster                           = aws_ecs_cluster.this.id
  task_definition                   = aws_ecs_task_definition.registry.arn
  desired_count                     = 1
  launch_type                       = "FARGATE"
  platform_version                  = "1.4.0"
  health_check_grace_period_seconds = 30

  network_configuration {
    subnets          = local.task_subnet_ids
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = var.public_tasks
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = "registry"
    container_port   = 8787
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  depends_on = [
    aws_lb_listener.https,
    aws_efs_mount_target.artifacts,
    aws_nat_gateway.this,
    aws_iam_role_policy_attachment.execution,
  ]
}

# Artifacts must survive task restarts. The registry writes them to API_ARTIFACTS_DIR,
# so they live on EFS.
resource "aws_efs_file_system" "artifacts" {
  encrypted      = true
  creation_token = "${var.name}-artifacts"
  tags           = { Name = "${var.name}-artifacts" }
}

resource "aws_efs_mount_target" "artifacts" {
  count           = 2
  file_system_id  = aws_efs_file_system.artifacts.id
  subnet_id       = local.private_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}
