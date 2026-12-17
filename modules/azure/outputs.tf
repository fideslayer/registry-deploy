output "ingress_fqdn" {
  description = "Hostname Azure assigned to the registry. Point a CNAME for domain at this value."
  value       = azurerm_container_app.registry.ingress[0].fqdn
}

output "custom_domain_verification_id" {
  description = "Value for the asuid TXT record of domain. Azure uses it to verify the custom domain. Read it with tofu output -raw."
  value       = azurerm_container_app.registry.custom_domain_verification_id
  # The azurerm provider marks this value sensitive, so OpenTofu requires the flag.
  sensitive = true
}

output "registry_url" {
  description = "Public https URL of the registry. Equals API_BASE_URL and the token audience."
  value       = local.base_url
}

output "database_fqdn" {
  description = "Private hostname of the PostgreSQL server. Reachable only inside the virtual network."
  value       = azurerm_postgresql_flexible_server.registry.fqdn
}

output "key_vault_name" {
  description = "Key Vault that holds the database URL and the auth-service API key."
  value       = azurerm_key_vault.registry.name
}

output "resource_group_name" {
  description = "Resource group that holds every resource of this module."
  value       = azurerm_resource_group.registry.name
}
