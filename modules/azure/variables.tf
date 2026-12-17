variable "region" {
  type        = string
  description = "Azure region, for example westeurope."
}

variable "domain" {
  type        = string
  description = "Public hostname of the registry, for example registry.example.com. Order: apply the container app first, then create the CNAME to ingress_fqdn and the asuid TXT record, then apply the rest. See README."
}

variable "registry_version" {
  type        = string
  description = "Registry release in bare SemVer form, for example 0.1.0. Used as the image tag: ghcr.io/fideslayer/registry:<registry_version>. No v prefix."

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.registry_version))
    error_message = "registry_version must be bare SemVer without a v prefix, for example 0.1.0."
  }
}

variable "registry_image" {
  type        = string
  description = "Registry image repository without tag."
  default     = "ghcr.io/fideslayer/registry"
}

variable "auth_service_url" {
  type        = string
  description = "Base URL of the FidesLayer auth-service the registry trusts. Also the expected token issuer."
}

variable "auth_service_api_key" {
  type        = string
  description = "API key the registry sends to the auth-service. Stored in Key Vault. Pass it as TF_VAR_auth_service_api_key."
  sensitive   = true
}

variable "scoped_token_jwks_url" {
  type        = string
  description = "JWKS URL that verifies scoped registry tokens. Empty disables the check."
  default     = ""
}

variable "cors_origin" {
  type        = string
  description = "Web app origin allowed by CORS, for example https://app.example.com."
}

variable "name_prefix" {
  type        = string
  description = "Short prefix for resource names. Starts with a lowercase letter, then lowercase letters or digits, 3 to 8 characters in all."
  default     = "flreg"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{2,7}$", var.name_prefix))
    error_message = "name_prefix must start with a letter and use 3 to 8 lowercase letters or digits."
  }
}

variable "public_access" {
  type        = bool
  description = "Public network access on Key Vault and the artifacts storage account. Default true, so GitHub-hosted runners with OIDC can reach them, as with the other clouds. Set false to use private endpoints only; then the runner must be inside the virtual network, for every plan and apply."
  default     = true
}

variable "tags" {
  type        = map(string)
  description = "Tags applied to every resource that supports them."
  default     = {}
}

variable "postgres_sku_name" {
  type        = string
  description = "PostgreSQL Flexible Server SKU, for example B_Standard_B1ms or GP_Standard_D2ds_v5."
  default     = "GP_Standard_D2ds_v5"
}

variable "postgres_storage_mb" {
  type        = number
  description = "PostgreSQL storage in megabytes."
  default     = 32768
}

variable "backup_retention_days" {
  type        = number
  description = "Days of PostgreSQL backups to keep (7 to 35)."
  default     = 35

  validation {
    condition     = var.backup_retention_days >= 7 && var.backup_retention_days <= 35
    error_message = "backup_retention_days must be between 7 and 35."
  }
}

variable "container_cpu" {
  type        = number
  description = "vCPU for the registry container."
  default     = 0.5
}

variable "container_memory" {
  type        = string
  description = "Memory for the registry container, for example 1Gi."
  default     = "1Gi"
}

variable "artifacts_share_quota_gb" {
  type        = number
  description = "Quota in GB of the Azure Files share that stores registry artifacts."
  default     = 100
}
