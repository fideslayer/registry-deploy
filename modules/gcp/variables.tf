variable "region" {
  type        = string
  description = "GCP region for every resource, for example europe-west1. Cloud Run domain mapping must be available in this region."
}

variable "domain" {
  type        = string
  description = "Public hostname of the registry, for example registry.example.com. The domain must be verified for the project (see README)."
}

variable "registry_version" {
  type        = string
  description = "Registry release in SemVer form without a v prefix, for example 0.1.0. Selects the ghcr.io/fideslayer/registry image tag."

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.registry_version))
    error_message = "registry_version must be SemVer without a v prefix, for example 0.1.0."
  }
}

variable "auth_service_url" {
  type        = string
  description = "Base URL of the FidesLayer auth-service. Used as AUTH_SERVICE_URL and as REGISTRY_TOKEN_ISSUER."
}

variable "auth_service_api_key" {
  type        = string
  description = "API key the registry sends to the auth-service. Stored in Secret Manager. Required: the Cloud Run service fails planning while it is null."
  sensitive   = true
  default     = null
}

variable "cors_origin" {
  type        = string
  description = "Web app origin allowed by CORS, for example https://app.example.com. Sent as API_CORS_ALLOWED_ORIGINS."
}

variable "scoped_token_jwks_url" {
  type        = string
  description = "JWKS URL that verifies scoped tokens, sent as REGISTRY_SCOPED_TOKEN_JWKS_URL. Empty string leaves it unset, as the Compose setup does."
  default     = ""
}

variable "registry_pull_token" {
  type        = string
  description = "Optional token that lets Artifact Registry pull ghcr.io/fideslayer/registry while the image is private. Stored in Secret Manager. Requires registry_pull_username. Leave null for a public image."
  sensitive   = true
  default     = null
}

variable "registry_pull_username" {
  type        = string
  description = "GitHub username that goes with registry_pull_token. Required when registry_pull_token is set."
  default     = null
}

variable "min_instances" {
  type        = number
  description = "Minimum Cloud Run instances. 1 avoids cold starts. 0 scales to zero."
  default     = 1

  validation {
    condition     = var.min_instances >= 0
    error_message = "min_instances must be 0 or more."
  }
}

variable "max_instances" {
  type        = number
  description = "Maximum Cloud Run instances."
  default     = 3

  validation {
    condition     = var.max_instances >= 1
    error_message = "max_instances must be 1 or more."
  }
}

variable "database_tier" {
  type        = string
  description = "Cloud SQL machine tier for the registry database, for example db-custom-1-3840."
  default     = "db-custom-1-3840"
}
