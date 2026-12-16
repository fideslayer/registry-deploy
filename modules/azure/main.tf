data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

resource "random_password" "postgres" {
  length  = 32
  special = false
}

locals {
  suffix = random_string.suffix.result
  # Storage account names allow lowercase letters and digits only.
  short = "${var.name_prefix}${local.suffix}"
  tags  = var.tags
  # The registry trusts its own https URL as the token audience.
  base_url     = "https://${var.domain}"
  image_tag    = "v${var.registry_version}"
  pull_enabled = var.registry_pull_token != null
  db_name      = "fideslayer_registry"
  db_user      = "fideslayer_api"
  database_url = "postgresql://${local.db_user}:${random_password.postgres.result}@${azurerm_postgresql_flexible_server.registry.fqdn}:5432/${local.db_name}?sslmode=require"
}

resource "azurerm_resource_group" "registry" {
  name     = "${var.name_prefix}-${local.suffix}-rg"
  location = var.region
  tags     = local.tags
}

# Network: one subnet for the Container Apps environment, one delegated to PostgreSQL.

resource "azurerm_virtual_network" "registry" {
  name                = "${var.name_prefix}-${local.suffix}-vnet"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  address_space       = ["10.20.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "apps" {
  name                 = "apps"
  resource_group_name  = azurerm_resource_group.registry.name
  virtual_network_name = azurerm_virtual_network.registry.name
  address_prefixes     = ["10.20.0.0/23"]

  delegation {
    name = "container-apps"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "postgres" {
  name                 = "postgres"
  resource_group_name  = azurerm_resource_group.registry.name
  virtual_network_name = azurerm_virtual_network.registry.name
  address_prefixes     = ["10.20.2.0/28"]

  delegation {
    name = "postgres"
    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_private_dns_zone" "postgres" {
  name                = "${local.short}.postgres.database.azure.com"
  resource_group_name = azurerm_resource_group.registry.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "postgres" {
  name                  = "postgres-link"
  resource_group_name   = azurerm_resource_group.registry.name
  private_dns_zone_name = azurerm_private_dns_zone.postgres.name
  virtual_network_id    = azurerm_virtual_network.registry.id
  tags                  = local.tags
}

# Database: private access only, backups, deletion lock.

resource "azurerm_postgresql_flexible_server" "registry" {
  name                          = "${var.name_prefix}-${local.suffix}-pg"
  resource_group_name           = azurerm_resource_group.registry.name
  location                      = azurerm_resource_group.registry.location
  version                       = "17"
  sku_name                      = var.postgres_sku_name
  storage_mb                    = var.postgres_storage_mb
  administrator_login           = local.db_user
  administrator_password        = random_password.postgres.result
  delegated_subnet_id           = azurerm_subnet.postgres.id
  private_dns_zone_id           = azurerm_private_dns_zone.postgres.id
  public_network_access_enabled = false
  backup_retention_days         = var.backup_retention_days
  geo_redundant_backup_enabled  = false
  tags                          = local.tags

  depends_on = [azurerm_private_dns_zone_virtual_network_link.postgres]
}

resource "azurerm_postgresql_flexible_server_configuration" "require_secure_transport" {
  name      = "require_secure_transport"
  server_id = azurerm_postgresql_flexible_server.registry.id
  value     = "ON"
}

resource "azurerm_postgresql_flexible_server_database" "registry" {
  name      = local.db_name
  server_id = azurerm_postgresql_flexible_server.registry.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_management_lock" "postgres" {
  name       = "registry-database-no-delete"
  scope      = azurerm_postgresql_flexible_server.registry.id
  lock_level = "CanNotDelete"
  notes      = "Protects registry data. Remove the lock before a planned teardown."
}

# Secrets: Key Vault holds the database URL and the auth-service key.

resource "azurerm_key_vault" "registry" {
  name                       = "${local.short}kv"
  location                   = azurerm_resource_group.registry.location
  resource_group_name        = azurerm_resource_group.registry.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = true
  soft_delete_retention_days = 90
  tags                       = local.tags
}

# The identity that applies this module writes secrets.
resource "azurerm_role_assignment" "deployer_secrets" {
  scope                = azurerm_key_vault.registry.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = data.azurerm_client_config.current.object_id
}

# The registry reads its secrets through this identity.
resource "azurerm_user_assigned_identity" "registry" {
  name                = "${var.name_prefix}-${local.suffix}-id"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "registry_secrets" {
  scope                = azurerm_key_vault.registry.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.registry.principal_id
}

resource "azurerm_key_vault_secret" "database_url" {
  name         = "registry-database-url"
  key_vault_id = azurerm_key_vault.registry.id
  value        = local.database_url
  depends_on   = [azurerm_role_assignment.deployer_secrets]
}

# TLS guard: the connection string must require TLS. Fails the plan with a warning if not.
check "database_url_requires_tls" {
  assert {
    condition     = strcontains(local.database_url, "sslmode=require") && !strcontains(local.database_url, "sslmode=disable")
    error_message = "API_DATABASE_URL must use sslmode=require, never sslmode=disable."
  }
}

resource "azurerm_key_vault_secret" "auth_api_key" {
  name         = "registry-auth-service-api-key"
  key_vault_id = azurerm_key_vault.registry.id
  value        = var.auth_service_api_key
  depends_on   = [azurerm_role_assignment.deployer_secrets]
}

# Artifacts: Azure Files share mounted at /artifacts.

resource "azurerm_storage_account" "artifacts" {
  name                            = "${local.short}st"
  resource_group_name             = azurerm_resource_group.registry.name
  location                        = azurerm_resource_group.registry.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags
}

resource "azurerm_storage_share" "artifacts" {
  name               = "artifacts"
  storage_account_id = azurerm_storage_account.artifacts.id
  quota              = var.artifacts_share_quota_gb
}

# Container Apps: registry container, probes, ingress, optional GHCR credentials.

resource "azurerm_log_analytics_workspace" "registry" {
  name                = "${var.name_prefix}-${local.suffix}-logs"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_container_app_environment" "registry" {
  name                       = "${var.name_prefix}-${local.suffix}-env"
  location                   = azurerm_resource_group.registry.location
  resource_group_name        = azurerm_resource_group.registry.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.registry.id
  infrastructure_subnet_id   = azurerm_subnet.apps.id
  tags                       = local.tags
}

resource "azurerm_container_app_environment_storage" "artifacts" {
  name                         = "artifacts"
  container_app_environment_id = azurerm_container_app_environment.registry.id
  account_name                 = azurerm_storage_account.artifacts.name
  share_name                   = azurerm_storage_share.artifacts.name
  access_key                   = azurerm_storage_account.artifacts.primary_access_key
  access_mode                  = "ReadWrite"
}

resource "azurerm_container_app" "registry" {
  name                         = "${var.name_prefix}-${local.suffix}-app"
  resource_group_name          = azurerm_resource_group.registry.name
  container_app_environment_id = azurerm_container_app_environment.registry.id
  revision_mode                = "Single"
  tags                         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.registry.id]
  }

  secret {
    name                = "database-url"
    key_vault_secret_id = azurerm_key_vault_secret.database_url.versionless_id
    identity            = azurerm_user_assigned_identity.registry.id
  }

  secret {
    name                = "auth-service-api-key"
    key_vault_secret_id = azurerm_key_vault_secret.auth_api_key.versionless_id
    identity            = azurerm_user_assigned_identity.registry.id
  }

  dynamic "secret" {
    for_each = local.pull_enabled ? [1] : []
    content {
      name  = "registry-pull-token"
      value = var.registry_pull_token
    }
  }

  dynamic "registry" {
    for_each = local.pull_enabled ? [1] : []
    content {
      server               = "ghcr.io"
      username             = var.registry_pull_username
      password_secret_name = "registry-pull-token"
    }
  }

  ingress {
    external_enabled = true
    target_port      = 8787
    transport        = "http"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 1
    max_replicas = 1

    volume {
      name         = "artifacts"
      storage_name = azurerm_container_app_environment_storage.artifacts.name
      storage_type = "AzureFile"
    }

    container {
      name   = "registry"
      image  = "${var.registry_image}:${local.image_tag}"
      cpu    = var.container_cpu
      memory = var.container_memory

      env {
        name  = "API_BIND_ADDR"
        value = "0.0.0.0:8787"
      }
      env {
        name  = "API_BASE_URL"
        value = local.base_url
      }
      env {
        name        = "API_DATABASE_URL"
        secret_name = "database-url"
      }
      env {
        name  = "API_ARTIFACTS_DIR"
        value = "/artifacts"
      }
      env {
        name  = "AUTH_SERVICE_URL"
        value = var.auth_service_url
      }
      env {
        name        = "AUTH_SERVICE_API_KEY"
        secret_name = "auth-service-api-key"
      }
      env {
        name  = "API_CORS_ALLOWED_ORIGINS"
        value = var.cors_origin
      }
      env {
        name  = "REGISTRY_TOKEN_ISSUER"
        value = var.auth_service_url
      }
      env {
        name  = "REGISTRY_SCOPED_TOKEN_JWKS_URL"
        value = var.scoped_token_jwks_url
      }
      env {
        name  = "RUST_LOG"
        value = "info"
      }

      volume_mounts {
        name = "artifacts"
        path = "/artifacts"
      }

      startup_probe {
        transport               = "HTTP"
        path                    = "/health"
        port                    = 8787
        interval_seconds        = 5
        failure_count_threshold = 12
      }

      liveness_probe {
        transport               = "HTTP"
        path                    = "/health"
        port                    = 8787
        interval_seconds        = 10
        failure_count_threshold = 3
      }

      readiness_probe {
        transport               = "HTTP"
        path                    = "/health"
        port                    = 8787
        interval_seconds        = 5
        failure_count_threshold = 3
      }
    }
  }

  depends_on = [
    azurerm_role_assignment.registry_secrets,
    azurerm_key_vault_secret.database_url,
    azurerm_key_vault_secret.auth_api_key,
  ]
}

# Custom domain with a managed certificate. Validation uses a CNAME, so DNS must point at ingress_fqdn first.

resource "azurerm_container_app_environment_managed_certificate" "registry" {
  name                         = "registry-${local.suffix}"
  container_app_environment_id = azurerm_container_app_environment.registry.id
  subject_name                 = var.domain
  domain_control_validation    = "CNAME"
}

resource "azurerm_container_app_custom_domain" "registry" {
  name                     = var.domain
  container_app_id         = azurerm_container_app.registry.id
  certificate_binding_type = "SniEnabled"
  # The provider picks the managed certificate for this domain. Create it first.
  depends_on = [azurerm_container_app_environment_managed_certificate.registry]
}
