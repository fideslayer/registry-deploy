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
  base_url = "https://${var.domain}"
  db_name  = "fideslayer_registry"
  db_user  = "fideslayer_api"
  # sslmode=require makes the registry refuse a plaintext database connection.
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
  name                   = "${var.name_prefix}-${local.suffix}-pg"
  resource_group_name    = azurerm_resource_group.registry.name
  location               = azurerm_resource_group.registry.location
  version                = "17"
  sku_name               = var.postgres_sku_name
  storage_mb             = var.postgres_storage_mb
  administrator_login    = local.db_user
  administrator_password = random_password.postgres.result
  delegated_subnet_id    = azurerm_subnet.postgres.id
  private_dns_zone_id    = azurerm_private_dns_zone.postgres.id
  # No public access: the server is reached only through the delegated subnet and the private DNS zone.
  public_network_access_enabled = false
  # Backups are kept for this many days (default 35, the Azure maximum).
  backup_retention_days        = var.backup_retention_days
  geo_redundant_backup_enabled = false
  tags                         = local.tags

  depends_on = [azurerm_private_dns_zone_virtual_network_link.postgres]

  # Azure assigns the zone at creation. Ignore it so later plans do not drift.
  lifecycle {
    ignore_changes = [zone]
  }
}

# The server refuses plaintext connections.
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

# The lock blocks deleting the database server from the portal or CLI. tofu destroy removes the lock first, then the server.
resource "azurerm_management_lock" "postgres" {
  name       = "registry-database-no-delete"
  scope      = azurerm_postgresql_flexible_server.registry.id
  lock_level = "CanNotDelete"
  notes      = "Protects registry data from deletion outside OpenTofu. Remove the lock before a manual teardown."

  # The lock also covers the database and its settings. The lock waits for them, so tofu destroy deletes the lock first.
  depends_on = [
    azurerm_postgresql_flexible_server_database.registry,
    azurerm_postgresql_flexible_server_configuration.require_secure_transport,
  ]
}

# Secrets: Key Vault holds the database URL and the auth-service key.

resource "azurerm_key_vault" "registry" {
  name                = "${local.short}kv"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"
  # Access goes through Azure RBAC. Purge protection and soft delete guard against accidental deletion.
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = var.public_access
  tags                          = local.tags
}

# The identity that applies this module writes secrets.
resource "azurerm_role_assignment" "deployer_secrets" {
  scope                = azurerm_key_vault.registry.id
  role_definition_name = "Key Vault Secrets Officer"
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

# RBAC changes take time to apply. Wait before the first secret write and the first revision.
resource "time_sleep" "rbac" {
  create_duration = "120s"
  depends_on      = [azurerm_role_assignment.deployer_secrets, azurerm_role_assignment.registry_secrets]
}

resource "azurerm_key_vault_secret" "database_url" {
  name         = "registry-database-url"
  key_vault_id = azurerm_key_vault.registry.id
  value        = local.database_url
  depends_on   = [time_sleep.rbac]
}

resource "azurerm_key_vault_secret" "auth_api_key" {
  name         = "registry-auth-service-api-key"
  key_vault_id = azurerm_key_vault.registry.id
  value        = var.auth_service_api_key
  depends_on   = [time_sleep.rbac]
}

# Artifacts: Azure Files share mounted at /artifacts.

resource "azurerm_storage_account" "artifacts" {
  name                     = "${local.short}st"
  resource_group_name      = azurerm_resource_group.registry.name
  location                 = azurerm_resource_group.registry.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  # Refuse old TLS versions and anonymous blob access.
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  https_traffic_only_enabled      = true
  public_network_access_enabled   = var.public_access
  tags                            = local.tags

  # The artifacts live only in this share. Soft delete keeps a deleted share for 30 days, so a deleted share can be restored.
  share_properties {
    retention_policy {
      days = 30
    }
  }
}

# The lock blocks deleting the storage account, and so the artifacts, from the portal or CLI. tofu destroy removes the lock first, then the account.
resource "azurerm_management_lock" "artifacts" {
  name       = "registry-artifacts-no-delete"
  scope      = azurerm_storage_account.artifacts.id
  lock_level = "CanNotDelete"
  notes      = "Protects registry artifacts from deletion outside OpenTofu. Remove the lock before a manual teardown."

  # The lock also covers the share and the private endpoint. The lock waits for them, so tofu destroy deletes the lock first.
  # The lock also blocks replacing the share (for example after a rename) and removing the private endpoint (when public_access turns true). Remove the lock by hand for those changes.
  depends_on = [
    azurerm_storage_share.artifacts,
    azurerm_private_endpoint.artifacts,
  ]
}

resource "azurerm_storage_share" "artifacts" {
  name               = "artifacts"
  storage_account_id = azurerm_storage_account.artifacts.id
  quota              = var.artifacts_share_quota_gb
}

# Private endpoints: Key Vault and the artifacts share are reached only inside the virtual network.

resource "azurerm_subnet" "private_endpoints" {
  name                 = "private-endpoints"
  resource_group_name  = azurerm_resource_group.registry.name
  virtual_network_name = azurerm_virtual_network.registry.name
  address_prefixes     = ["10.20.2.16/28"]
}

resource "azurerm_private_dns_zone" "vault" {
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = azurerm_resource_group.registry.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "vault" {
  name                  = "vault-link"
  resource_group_name   = azurerm_resource_group.registry.name
  private_dns_zone_name = azurerm_private_dns_zone.vault.name
  virtual_network_id    = azurerm_virtual_network.registry.id
  tags                  = local.tags
}

resource "azurerm_private_endpoint" "vault" {
  # Private access is an opt-in (public_access = false).
  count               = var.public_access ? 0 : 1
  name                = "${var.name_prefix}-${local.suffix}-kv-pe"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = "vault"
    private_connection_resource_id = azurerm_key_vault.registry.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "vault"
    private_dns_zone_ids = [azurerm_private_dns_zone.vault.id]
  }
}

resource "azurerm_private_dns_zone" "file" {
  name                = "privatelink.file.core.windows.net"
  resource_group_name = azurerm_resource_group.registry.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "file" {
  name                  = "file-link"
  resource_group_name   = azurerm_resource_group.registry.name
  private_dns_zone_name = azurerm_private_dns_zone.file.name
  virtual_network_id    = azurerm_virtual_network.registry.id
  tags                  = local.tags
}

resource "azurerm_private_endpoint" "artifacts" {
  # Private access is an opt-in (public_access = false).
  count               = var.public_access ? 0 : 1
  name                = "${var.name_prefix}-${local.suffix}-st-pe"
  location            = azurerm_resource_group.registry.location
  resource_group_name = azurerm_resource_group.registry.name
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = "artifacts"
    private_connection_resource_id = azurerm_storage_account.artifacts.id
    subresource_names              = ["file"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "file"
    private_dns_zone_ids = [azurerm_private_dns_zone.file.id]
  }
}

# Container Apps: registry container, probes, ingress.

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

  # The subnet is delegated, so the environment is a workload-profiles environment.
  # The Consumption profile bills only for the capacity the registry uses.
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
}

resource "azurerm_container_app_environment_storage" "artifacts" {
  name                         = "artifacts"
  container_app_environment_id = azurerm_container_app_environment.registry.id
  account_name                 = azurerm_storage_account.artifacts.name
  share_name                   = azurerm_storage_share.artifacts.name
  access_key                   = azurerm_storage_account.artifacts.primary_access_key
  access_mode                  = "ReadWrite"
  # The share mounts through the private endpoint, so the endpoint must exist first.
  depends_on = [azurerm_private_endpoint.artifacts, azurerm_private_dns_zone_virtual_network_link.file]
}

resource "azurerm_container_app" "registry" {
  name                         = "${var.name_prefix}-${local.suffix}-app"
  resource_group_name          = azurerm_resource_group.registry.name
  container_app_environment_id = azurerm_container_app_environment.registry.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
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
      image  = "${var.registry_image}:${var.registry_version}"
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
    time_sleep.rbac,
    azurerm_key_vault_secret.database_url,
    azurerm_key_vault_secret.auth_api_key,
    azurerm_private_endpoint.vault,
    azurerm_private_endpoint.artifacts,
    azurerm_private_dns_zone_virtual_network_link.vault,
    azurerm_private_dns_zone_virtual_network_link.file,
  ]
}

# Custom domain and managed certificate. Azure Container Apps issues a managed
# certificate only for a hostname already added to the app. So the custom domain
# comes first, and the certificate depends on it. Validation uses a CNAME, so DNS
# must point at ingress_fqdn before the certificate can validate.
# Pattern: upstream docs, azurerm_container_app_custom_domain (Example Usage -
# Managed Certificate) and azurerm_container_app_environment_managed_certificate.

resource "azurerm_container_app_custom_domain" "registry" {
  name             = var.domain
  container_app_id = azurerm_container_app.registry.id

  lifecycle {
    # The managed certificate sets these values. Ignore them so Terraform does not recreate the domain.
    ignore_changes = [certificate_binding_type, container_app_environment_certificate_id]
  }
}

resource "azurerm_container_app_environment_managed_certificate" "registry" {
  name                         = "registry-${local.suffix}"
  container_app_environment_id = azurerm_container_app_environment.registry.id
  subject_name                 = var.domain
  domain_control_validation    = "CNAME"

  depends_on = [azurerm_container_app_custom_domain.registry]
}

# Binding. Creating the managed certificate does not update the custom domain, so
# bind the certificate to the hostname with azapi. The azurerm custom domain keeps
# its ignore_changes, so the two resources do not fight.
# Docs: https://learn.microsoft.com/azure/container-apps/custom-domains-certificates
resource "azapi_update_resource" "custom_domain_binding" {
  type        = "Microsoft.App/containerApps@2024-03-01"
  resource_id = azurerm_container_app.registry.id

  body = {
    properties = {
      configuration = {
        ingress = {
          customDomains = [
            {
              name          = var.domain
              certificateId = azurerm_container_app_environment_managed_certificate.registry.id
              bindingType   = "SniEnabled"
            }
          ]
        }
      }
    }
  }
}

# Destroy order. Azure refuses to delete a certificate that is bound to a hostname.
# This action runs only on destroy. It sets the binding to Disabled before the
# certificate is deleted, because depends_on makes it run first.
# Docs: https://learn.microsoft.com/azure/container-apps/custom-domains-certificates
resource "azapi_resource_action" "unbind_custom_domain" {
  type        = "Microsoft.App/containerApps@2024-03-01"
  resource_id = azurerm_container_app.registry.id
  method      = "PATCH"
  when        = "destroy"

  body = {
    properties = {
      configuration = {
        ingress = {
          customDomains = [
            {
              name        = var.domain
              bindingType = "Disabled"
            }
          ]
        }
      }
    }
  }

  depends_on = [
    azapi_update_resource.custom_domain_binding,
    azurerm_container_app_environment_managed_certificate.registry,
  ]
}
