output "registry_url" {
  description = "Public https URL of the registry."
  value       = module.registry.registry_url
}

output "load_balancer_dns_name" {
  description = "Point a DNS ALIAS or CNAME for the domain at this value."
  value       = module.registry.load_balancer_dns_name
}

output "acm_validation_records" {
  description = "DNS records that validate the certificate. Add them, then apply again if the HTTPS listener failed."
  value       = module.registry.acm_validation_records
}

output "database_endpoint" {
  description = "Private hostname of the RDS instance. Used in API_DATABASE_URL."
  value       = module.registry.database_endpoint
}

output "database_master_user_secret_arn" {
  description = "Secrets Manager secret with the RDS master password. Read it to build API_DATABASE_URL."
  value       = module.registry.database_master_user_secret_arn
}

output "database_url_secret_name" {
  description = "Secrets Manager secret that holds API_DATABASE_URL. Set its value after apply."
  value       = module.registry.database_url_secret_name
}

output "auth_api_key_secret_name" {
  description = "Secrets Manager secret that holds AUTH_SERVICE_API_KEY. Set its value before the first task starts."
  value       = module.registry.auth_api_key_secret_name
}

output "ecs_cluster_name" {
  description = "ECS cluster that runs the registry."
  value       = module.registry.ecs_cluster_name
}

output "ecs_service_name" {
  description = "ECS service that runs the registry."
  value       = module.registry.ecs_service_name
}

output "alb_access_logs_bucket" {
  description = "S3 bucket with load balancer access logs. Null when alb_access_logs_enabled is false."
  value       = module.registry.alb_access_logs_bucket
}
