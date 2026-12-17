mock_provider "random" {}

mock_provider "aws" {
  # Tests run without AWS. ARNs and JSON documents need real-looking values.
  mock_resource "aws_lb" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:loadbalancer/app/test/abc"
    }
  }

  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-central-1:123456789012:targetgroup/test/abc"
    }
  }

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-central-1:123456789012:certificate/created"
    }
  }

  mock_resource "aws_db_instance" {
    defaults = {
      master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:eu-central-1:123456789012:secret:rds!test", kms_key_id = "", secret_status = "active" }]
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/test"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_availability_zones" {
    defaults = {
      names = ["eu-central-1a", "eu-central-1b"]
    }
  }
}

variables {
  region              = "eu-central-1"
  domain              = "registry.example.com"
  registry_version    = "0.1.0"
  auth_service_url    = "https://auth.example.com"
  cors_origin         = "https://app.example.com"
  acm_certificate_arn = "arn:aws:acm:eu-central-1:123456789012:certificate/test"
}

run "plan_defaults_are_protected" {
  command = plan

  assert {
    condition     = aws_db_instance.this.deletion_protection == true
    error_message = "RDS instance must have deletion protection on."
  }

  assert {
    condition     = aws_db_instance.this.publicly_accessible == false
    error_message = "RDS instance must not have a public endpoint."
  }

  assert {
    condition     = !strcontains(aws_secretsmanager_secret_version.database_url.secret_string, "sslmode=disable")
    error_message = "API_DATABASE_URL must never contain sslmode=disable."
  }

  assert {
    condition     = strcontains(aws_secretsmanager_secret_version.database_url.secret_string, "sslmode=require")
    error_message = "API_DATABASE_URL must use sslmode=require."
  }

  assert {
    condition     = contains([for p in aws_db_parameter_group.tls.parameter : p.value if p.name == "rds.force_ssl"], "1")
    error_message = "rds.force_ssl must be 1."
  }

  assert {
    condition     = aws_ecs_service.registry.network_configuration[0].assign_public_ip == false
    error_message = "Tasks must not get public IPs by default."
  }

  assert {
    condition     = aws_lb.this.enable_deletion_protection == true
    error_message = "Load balancer must have deletion protection on."
  }

  assert {
    condition     = length(aws_s3_bucket.alb_logs) == 1
    error_message = "ALB access logs bucket must exist by default."
  }
}

run "access_logs_can_be_turned_off" {
  command = plan

  variables {
    alb_access_logs_enabled = false
  }

  assert {
    condition     = length(aws_s3_bucket.alb_logs) == 0
    error_message = "No access logs bucket when alb_access_logs_enabled is false."
  }
}

run "public_tasks_skip_nat" {
  command = plan

  variables {
    public_tasks = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0
    error_message = "No NAT gateway when public_tasks is true."
  }
}

run "default_path_creates_certificate" {
  command = plan

  variables {
    acm_certificate_arn = null
  }

  assert {
    condition     = length(aws_acm_certificate.this) == 1
    error_message = "A certificate must be created when acm_certificate_arn is null."
  }
}
