terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

provider "aws" {
  region = var.region
}

# Pinned module ref. Renovate proposes bumps as pull requests.
module "registry" {
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/aws?ref=v0.1.0"

  region           = var.region
  domain           = var.domain
  registry_version = var.registry_version
  auth_service_url = var.auth_service_url
  cors_origin      = var.cors_origin
}
