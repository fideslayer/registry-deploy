terraform {
  required_version = ">= 1.6.0"
}

# Subscription, tenant and client come from ARM_* variables set by deploy.yml.
provider "azurerm" {
  features {}
}

# Pinned module ref. Renovate proposes bumps as pull requests.
module "registry" {
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/azure?ref=v0.1.0"

  region               = var.region
  domain               = var.domain
  registry_version     = var.registry_version
  auth_service_url     = var.auth_service_url
  auth_service_api_key = var.auth_service_api_key
  cors_origin          = var.cors_origin
}
