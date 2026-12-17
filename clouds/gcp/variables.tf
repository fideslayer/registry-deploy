variable "region" {
  type        = string
  description = "GCP region, for example europe-west1."
}

variable "domain" {
  type        = string
  description = "Public hostname of the registry, for example registry.example.com."
}

variable "registry_version" {
  type        = string
  description = "Registry release in SemVer form, for example 0.1.0."

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.registry_version))
    error_message = "registry_version must be SemVer without a v prefix, for example 0.1.0."
  }
}

variable "auth_service_url" {
  type        = string
  description = "Base URL of the FidesLayer auth-service the registry trusts."
}

variable "cors_origin" {
  type        = string
  description = "Web app origin allowed by CORS, for example https://app.example.com."
}

variable "project" {
  type        = string
  description = "GCP project ID that hosts the registry, for example my-registry-project."
}

variable "auth_service_api_key" {
  type        = string
  description = "API key the registry sends to the auth-service. Set it with TF_VAR_auth_service_api_key, not in a tfvars file."
  sensitive   = true

  validation {
    condition     = length(trimspace(var.auth_service_api_key)) > 0
    error_message = "Set AUTH_SERVICE_API_KEY: the repository secret in CI, or TF_VAR_auth_service_api_key locally. Fork pull requests get no secrets."
  }
}
