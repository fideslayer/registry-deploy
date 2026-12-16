output "registry_url" {
  description = "Public https URL of the registry. Same value as API_BASE_URL and the workspace registry URL."
  value       = "https://${var.domain}"
}

output "cloud_run_url" {
  description = "Default Cloud Run URL. Works before the DNS record points at the domain."
  value       = google_cloud_run_v2_service.registry.uri
}

output "dns_records" {
  description = "DNS records to create for var.domain. Empty until the domain mapping reports its records."
  value       = try(google_cloud_run_domain_mapping.registry.status[0].resource_records, [])
}
