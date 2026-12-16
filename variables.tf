variable "cloud" {
  type        = string
  description = "Target cloud: gcp, aws or azure."

  validation {
    condition     = contains(["gcp", "aws", "azure"], var.cloud)
    error_message = "cloud must be gcp, aws or azure."
  }
}

variable "region" {
  type        = string
  description = "Cloud region, for example europe-west1, eu-central-1 or westeurope."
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

variable "registry_pull_token" {
  type        = string
  description = "Pull token for ghcr.io/fideslayer/registry. Set it with TF_VAR_registry_pull_token from a GitHub secret. Never put it in a tfvars file."
  sensitive   = true
  default     = null
}
