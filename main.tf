terraform {
  required_version = ">= 1.6.0"
}

# Terraform cannot make a module source conditional, so each cloud has its own
# block. Only the block matching var.cloud is created.
# The ref is pinned. Renovate proposes bumps as pull requests. Keep all three in sync.

module "registry_gcp" {
  count  = var.cloud == "gcp" ? 1 : 0
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/gcp?ref=v0.1.0"

  region              = var.region
  domain              = var.domain
  registry_version    = var.registry_version
  auth_service_url    = var.auth_service_url
  cors_origin         = var.cors_origin
  registry_pull_token = var.registry_pull_token
}

module "registry_aws" {
  count  = var.cloud == "aws" ? 1 : 0
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/aws?ref=v0.1.0"

  region              = var.region
  domain              = var.domain
  registry_version    = var.registry_version
  auth_service_url    = var.auth_service_url
  cors_origin         = var.cors_origin
  registry_pull_token = var.registry_pull_token
}

module "registry_azure" {
  count  = var.cloud == "azure" ? 1 : 0
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/azure?ref=v0.1.0"

  region              = var.region
  domain              = var.domain
  registry_version    = var.registry_version
  auth_service_url    = var.auth_service_url
  cors_origin         = var.cors_origin
  registry_pull_token = var.registry_pull_token
}
