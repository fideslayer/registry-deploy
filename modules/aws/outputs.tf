output "registry_url" {
  description = "Public https URL of the registry. Equals API_BASE_URL."
  value       = "https://${var.domain}"
}

output "load_balancer_dns_name" {
  description = "Point a DNS ALIAS (or CNAME) for domain at this name."
  value       = aws_lb.this.dns_name
}

output "acm_validation_records" {
  description = "DNS records that validate the new ACM certificate. Empty when acm_certificate_arn is set."
  value       = one(aws_acm_certificate.this[*].domain_validation_options)
}

output "auth_api_key_secret_name" {
  description = "Secrets Manager secret that holds AUTH_SERVICE_API_KEY. Set its value before the first task starts."
  value       = aws_secretsmanager_secret.auth_api_key.name
}

output "ecs_cluster_name" {
  description = "ECS cluster that runs the registry service."
  value       = aws_ecs_cluster.this.name
}

output "ecs_service_name" {
  description = "ECS service that runs the registry."
  value       = aws_ecs_service.registry.name
}

output "database_endpoint" {
  description = "RDS endpoint address. Reachable from registry tasks only."
  value       = aws_db_instance.this.address
}

output "database_master_user_secret_arn" {
  description = "RDS-managed secret that holds the master username and password. Read it once to build the database URL secret (see README)."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "database_url_secret_name" {
  description = "Secrets Manager secret that holds API_DATABASE_URL. Set its value after apply (see README)."
  value       = aws_secretsmanager_secret.database_url.name
}

output "alb_access_logs_bucket" {
  description = "S3 bucket that receives ALB access logs. Empty when alb_access_logs_enabled is false."
  value       = one(aws_s3_bucket.alb_logs[*].bucket)
}
