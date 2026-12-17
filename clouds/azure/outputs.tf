output "ingress_fqdn" {
  description = "Hostname Azure assigned to the registry. Point a CNAME for the domain at this value."
  value       = module.registry.ingress_fqdn
}

output "custom_domain_verification_id" {
  description = "Value for the asuid TXT record of the domain. Read it with tofu output -raw."
  value       = module.registry.custom_domain_verification_id
  sensitive   = true
}

output "registry_url" {
  description = "Public https URL of the registry."
  value       = module.registry.registry_url
}

output "database_fqdn" {
  description = "Private hostname of the PostgreSQL server."
  value       = module.registry.database_fqdn
}

output "key_vault_name" {
  description = "Key Vault that holds the database URL and the auth-service API key."
  value       = module.registry.key_vault_name
}

output "resource_group_name" {
  description = "Resource group of all module resources."
  value       = module.registry.resource_group_name
}
